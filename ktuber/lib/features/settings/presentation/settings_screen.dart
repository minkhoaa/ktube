import 'package:flutter/material.dart';
import '../../../core/player/sponsor_block_service.dart';
import '../../../core/storage/backup_restore_service.dart';
import '../../history/providers/history_provider.dart';
import '../../playlist/providers/user_playlists_provider.dart';
import '../../subscriptions/providers/subscriptions_provider.dart';
import '../../sound_effects/providers/equalizer_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/player/android_media3_backend.dart';
import '../../../core/theme/ktuber_icons.dart';
import '../../../core/storage/settings_store.dart';
import '../../auth/providers/incognito_mode_provider.dart';
import '../../../core/theme/ktuber_surfaces.dart';
import '../../../core/theme/yt_theme.dart';
import '../../player/providers/player_provider.dart';
import '../providers/app_update_provider.dart';
import '../providers/settings_provider.dart';
import 'widgets/app_update_dialog.dart';

final _cacheSize = FutureProvider.autoDispose<int>((ref) async {
  final media = await AndroidMedia3Backend.getCacheSizeBytes();
  return media + PaintingBinding.instance.imageCache.currentSizeBytes;
});

String _searchKey(String text) {
  const accents = [
    'àáạảãâầấậẩẫăằắặẳẵ',
    'èéẹẻẽêềếệểễ',
    'ìíịỉĩ',
    'òóọỏõôồốộổỗơờớợởỡ',
    'ùúụủũưừứựửữ',
    'ỳýỵỷỹ',
    'đ',
  ];
  var normalized = text.toLowerCase().replaceAll(RegExp('[\u0300-\u036f]'), '');
  for (var i = 0; i < accents.length; i++) {
    normalized = normalized.replaceAll(RegExp('[${accents[i]}]'), 'aeiouyd'[i]);
  }
  return normalized;
}

const _english = <String, String>{
  'Giao diện & Chủ đề': 'appearance theme',
  'Chế độ giao diện': 'dark light system theme',
  'Tua khi chạm đúp': 'double tap seek duration',
  'Chất lượng phát mặc định': 'playback quality',
  'Mạng Wi-Fi': 'wifi network',
  'Mạng di động (4G/5G)': 'cellular mobile data',
  'Ưu tiên lồng tiếng Tiếng Việt': 'vietnamese dubbing audio language',
  'Tự động phát': 'autoplay',
  'Chế độ phát dưới nền': 'background playback',
  'Bộ nhớ & Dữ liệu': 'storage data',
  'Cập nhật ứng dụng': 'app updates',
  'Phát video': 'playback',
  'Tốc độ phát mặc định': 'default playback speed',
  'Bật cử chỉ trình phát': 'player gestures brightness volume scrub',
  'Phụ đề mặc định (cỡ chữ & độ mờ nền)':
      'default captions subtitles font opacity',
  'Bỏ qua khoảng lặng (Skip Silence)': 'skip silence audio podcast',
  'Loại đoạn SponsorBlock': 'sponsorblock categories segments filter',
  'Nội dung & Tập trung': 'content distraction free focus',
  'Quốc gia / Vùng nội dung': 'country region location gl trending',
  'Nhắc nghỉ giải lao': 'take a break reminder wellness timer',
  'Ẩn Shorts': 'hide shorts',
  'Ẩn bình luận': 'hide comments',
  'Ẩn video đề xuất': 'hide related recommended videos',
  'Chế độ ẩn danh': 'incognito private history',
  'Sao lưu & Khôi phục dữ liệu': 'backup restore local data',
};

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  String _query = '';
  bool _backupBusy = false;

  Future<void> _runBackup(
    String success,
    Future<void> Function() action,
  ) async {
    if (_backupBusy) return;
    setState(() => _backupBusy = true);
    String message;
    try {
      await action();
      message = success;
    } on FormatException catch (error) {
      message = error.message;
    } catch (_) {
      message = 'Không thể xử lý bản sao lưu.';
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
    if (mounted && message.isNotEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _restoreBackup({required bool fromFile}) async {
    final service = ref.read(backupRestoreServiceProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    final input = fromFile
        ? await service.readBackupFile()
        : await _pasteBackup(service);
    if (!mounted || input == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Khôi phục bản sao lưu?'),
        content: const Text(
          'Thao tác này sẽ ghi đè cài đặt, danh sách phát, kênh đăng ký và lịch sử hiện tại trên thiết bị.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Ghi đè'),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    await container.read(equalizerProvider.notifier).flushPendingSave();
    await service.restoreJson(input);
    container.invalidate(settingsProvider);
    container.invalidate(equalizerProvider);
    await container.read(equalizerProvider.notifier).ready;
    container.invalidate(userPlaylistsProvider);
    container.invalidate(localSubscribedIdsProvider);
    container.invalidate(subscriptionsProvider);
    container.invalidate(historyProvider);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Đã khôi phục dữ liệu cục bộ')),
    );
  }

  Future<String?> _pasteBackup(BackupRestoreService service) async {
    final text = await service.readClipboardJson();
    if (!mounted) return null;
    var input = text;
    return showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('Dán JSON sao lưu'),
        content: TextFormField(
          initialValue: text,
          onChanged: (value) => input = value,
          minLines: 3,
          maxLines: 8,
          decoration: const InputDecoration(labelText: 'JSON sao lưu'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, input),
            child: const Text('Tiếp tục'),
          ),
        ],
      ),
    );
  }

  void _showChoices<T>(
    BuildContext context, {
    required String title,
    required Iterable<(T, String)> choices,
    required T current,
    required ValueChanged<T> onSelected,
  }) {
    showDialog<void>(
      context: context,
      builder: (ctx) {
        final p = ctx.palette;
        return AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          titlePadding: const EdgeInsets.only(top: 24),
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          title: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: p.inkPrimary,
              ),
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
                  selectedColor: p.inkPrimary,
                  title: Text(
                    label,
                    style: TextStyle(
                      fontWeight: value == current
                          ? FontWeight.w700
                          : FontWeight.w400,
                      color: value == current ? p.inkPrimary : p.inkSecondary,
                    ),
                  ),
                  trailing: value == current
                      ? Icon(
                          KtuberIcons.check,
                          color: p.navActiveIcon,
                          size: 18,
                        )
                      : null,
                  onTap: () {
                    onSelected(value);
                    Navigator.pop(ctx);
                  },
                ),
            ],
          ),
        );
      },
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
        (ThemeMode.dark, 'Tối'),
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
        scrollable: true,
        title: const Text('Xóa bộ nhớ đệm?'),
        content: const Text(
          'Video đã tải xuống, danh sách phát, lịch sử và cài đặt sẽ được giữ lại.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: ctx.palette.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Xóa'),
          ),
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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          cleared ? 'Đã xóa bộ nhớ đệm' : 'Không thể xóa bộ nhớ đệm Media3',
        ),
      ),
    );
  }

  Future<void> _editUpdateUrl(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController(
      text: ref.read(settingsProvider).updateManifestUrl,
    );
    try {
      final saved = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: const Text('Nguồn cập nhật (version.json)'),
          content: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              hintText: 'https://.../version.json',
              helperText:
                  'Chỉ hỗ trợ liên kết HTTPS tới file version.json từ GitHub Releases hoặc Cloudflare R2.',
              helperMaxLines: 2,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                controller.text = kDefaultUpdateManifestUrl;
                controller.selection = TextSelection.collapsed(
                  offset: controller.text.length,
                );
              },
              child: const Text('Mặc định'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Hủy'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, controller.text.trim()),
              child: const Text('Lưu'),
            ),
          ],
        ),
      );
      if (saved != null && context.mounted) {
        ref.read(settingsProvider.notifier).setUpdateManifestUrl(saved);
      }
    } finally {
      controller.dispose();
    }
  }

  Future<void> _checkUpdates(BuildContext context, WidgetRef ref) async {
    final notifier = ref.read(appUpdateProvider.notifier);
    final hasUpdate = await notifier.checkForUpdate(silent: false);
    if (!context.mounted) return;
    if (hasUpdate) {
      await showAppUpdateDialog(context);
      return;
    }
    final state = ref.read(appUpdateProvider);
    final message = switch (state.status) {
      AppUpdateStatus.upToDate =>
        'Bạn đang dùng phiên bản mới nhất (${state.currentVersion?.displayLabel ?? ''}).',
      AppUpdateStatus.error =>
        state.errorMessage ?? 'Không thể kiểm tra cập nhật.',
      _ => null,
    };
    if (message != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }

  void _sponsorCategoriesDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialog) => Consumer(
        builder: (context, ref, _) {
          final enabled = ref
              .watch(settingsProvider.select((s) => s.sponsorBlockCategories))
              .toSet();
          final notifier = ref.read(settingsProvider.notifier);
          return AlertDialog(
            scrollable: true,
            title: const Text('Loại đoạn SponsorBlock'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final entry in SponsorSegment.categories.entries)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: entry.value.$2,
                        shape: BoxShape.circle,
                      ),
                    ),
                    title: Text(
                      entry.value.$1[0].toUpperCase() +
                          entry.value.$1.substring(1),
                    ),
                    value: enabled.contains(entry.key),
                    onChanged: (checked) => notifier.toggleSponsorBlockCategory(
                      entry.key,
                      checked == true,
                    ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Xong'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _captionDefaults(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialog) => Consumer(
        builder: (context, ref, _) {
          final settings = ref.watch(settingsProvider);
          final notifier = ref.read(settingsProvider.notifier);
          final font = settings.captionFontScale.clamp(.75, 2.0);
          final opacity = settings.captionBgOpacity;
          return AlertDialog(
            scrollable: true,
            title: const Text('Phụ đề mặc định'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Bật phụ đề'),
                  value: settings.captionsEnabled,
                  onChanged: notifier.setCaptions,
                ),
                Text('Cỡ chữ: ${(font * 100).round()}%'),
                Slider(
                  min: .75,
                  max: 2,
                  divisions: 5,
                  value: font,
                  semanticFormatterCallback: (value) =>
                      'Cỡ chữ ${(value * 100).round()}%',
                  onChanged: notifier.setCaptionFontScale,
                ),
                Text('Độ mờ nền: ${(opacity * 100).round()}%'),
                Slider(
                  divisions: 20,
                  value: opacity,
                  semanticFormatterCallback: (value) =>
                      'Độ mờ nền ${(value * 100).round()}%',
                  onChanged: notifier.setCaptionBgOpacity,
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Xong'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final updateState = ref.watch(
      appUpdateProvider.select(
        (state) => (
          status: state.status,
          availableUpdate: state.availableUpdate,
          currentVersion: state.currentVersion,
          isBusy: state.isBusy,
        ),
      ),
    );
    final size = ref.watch(_cacheSize);
    const modes = {
      'always': 'Luôn bật',
      'headphones': 'Tai nghe & loa ngoài',
      'off': 'Tắt',
    };
    Widget choice(
      IconData icon,
      String title,
      String value,
      VoidCallback open,
    ) => ListTile(
      leading: Icon(icon, color: p.inkPrimary),
      title: Text(title),
      subtitle: Text(value),
      trailing: Icon(KtuberIcons.chevronRight, color: p.inkSecondary, size: 18),
      onTap: open,
    );

    final terms = _searchKey(
      _query,
    ).trim().split(RegExp(r'\s+')).where((term) => term.isNotEmpty);
    Iterable<Widget> group(String label, List<Widget> tiles) sync* {
      final section = '$label ${_english[label] ?? ''}';
      final matching = tiles.where((tile) {
        final (title, subtitle) = switch (tile) {
          ListTile() => (tile.title, tile.subtitle),
          SwitchListTile() => (tile.title, tile.subtitle),
          _ => (null, null),
        };
        final name = title is Text ? title.data ?? '' : '';
        final sub = subtitle is Text ? subtitle.data ?? '' : '';
        final key = _searchKey('$section $name $sub ${_english[name] ?? ''}');
        return terms.every(key.contains);
      }).toList();
      if (matching.isEmpty) return;
      yield KtuberGroupLabel(label);
      yield KtuberGroupedCard(children: matching);
    }

    final groups = <Widget>[
      ...group('Giao diện & Chủ đề', [
        choice(
          KtuberIcons.darkMode,
          'Chế độ giao diện',
          switch (settings.themeMode) {
            ThemeMode.dark => 'Tối',
            ThemeMode.light => 'Sáng',
            ThemeMode.system => 'Theo hệ thống',
          },
          () => _showThemeDialog(context, ref),
        ),
        choice(
          KtuberIcons.doubleTap,
          'Tua khi chạm đúp',
          '${settings.doubleTapSeekSeconds} giây',
          () => _showSeekDurationDialog(context, ref),
        ),
        SwitchListTile(
          title: const Text('Nền đen thuần (OLED)'),
          subtitle: const Text('Dùng nền đen khi giao diện tối đang bật'),
          value: settings.oledTrueBlack,
          onChanged: notifier.setOledTrueBlack,
        ),
      ]),
      ...group('Chất lượng phát mặc định', [
        choice(
          KtuberIcons.wifi,
          'Mạng Wi-Fi',
          settings.defaultWifiQuality,
          () => _showQualityDialog(context, ref, true),
        ),
        choice(
          KtuberIcons.cellular,
          'Mạng di động (4G/5G)',
          settings.defaultCellularQuality,
          () => _showQualityDialog(context, ref, false),
        ),
        SwitchListTile(
          secondary: Icon(KtuberIcons.voiceDub, color: p.inkPrimary),
          title: const Text('Ưu tiên lồng tiếng Tiếng Việt'),
          subtitle: const Text('Tự động chọn track âm thanh tiếng Việt nếu có'),
          value: settings.prioritizeVietnameseDub,
          onChanged: notifier.toggleVietnameseDub,
        ),
        SwitchListTile(
          secondary: Icon(KtuberIcons.playCircleOutline, color: p.inkPrimary),
          title: const Text('Tự động phát'),
          value: settings.autoplayEnabled,
          onChanged: notifier.setAutoplayEnabled,
        ),
        SwitchListTile(
          secondary: Icon(KtuberIcons.pip, color: p.inkPrimary),
          title: const Text('Tự động vào Hình trong Hình (Auto-PiP)'),
          value: settings.autoPipEnabled,
          onChanged: notifier.setAutoPipEnabled,
        ),
      ]),
      ...group('Bộ nhớ & Dữ liệu', [
        ListTile(
          leading: Icon(KtuberIcons.clean, color: p.inkPrimary),
          title: const Text('Xóa bộ nhớ đệm (Cache)'),
          subtitle: Text(
            size.when(
              data: (bytes) => '${(bytes / 1048576).toStringAsFixed(2)} MB',
              loading: () => 'Đang tính…',
              error: (_, _) => 'Không thể đọc dung lượng',
            ),
          ),
          onTap: () => _clearCache(context, ref),
        ),
      ]),
      ...group('Cập nhật ứng dụng', [
        ListTile(
          leading: Icon(KtuberIcons.update, color: p.inkPrimary),
          title: const Text('Kiểm tra cập nhật'),
          subtitle: Text(
            updateState.status == AppUpdateStatus.checking
                ? 'Đang kiểm tra bản mới...'
                : updateState.status == AppUpdateStatus.available &&
                      updateState.availableUpdate != null
                ? 'Có bản mới v${updateState.availableUpdate!.versionName} — bấm để cài đè'
                : updateState.currentVersion != null
                ? 'Hiện tại: ${updateState.currentVersion!.displayLabel} · ${updateState.currentVersion!.primaryAbi}'
                : 'Cài đè giữ nguyên đăng nhập và dữ liệu',
          ),
          trailing: updateState.status == AppUpdateStatus.checking
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: p.actionBg,
                  ),
                )
              : Icon(KtuberIcons.chevronRight, color: p.inkSecondary, size: 18),
          onTap: updateState.isBusy
              ? null
              : () {
                  if (updateState.status == AppUpdateStatus.available &&
                      updateState.availableUpdate != null) {
                    showAppUpdateDialog(context);
                  } else {
                    _checkUpdates(context, ref);
                  }
                },
        ),
        SwitchListTile(
          secondary: Icon(KtuberIcons.refresh, color: p.inkPrimary),
          title: const Text('Tự động kiểm tra cập nhật'),
          subtitle: const Text(
            'Tự kiểm tra bản mới định kỳ khi có cấu hình nguồn cập nhật',
          ),
          value: settings.autoCheckUpdates,
          onChanged: notifier.setAutoCheckUpdates,
        ),
        choice(
          KtuberIcons.link,
          'Nguồn cập nhật (version.json)',
          settings.updateManifestUrl.isEmpty
              ? 'Chưa cấu hình'
              : settings.updateManifestUrl,
          () => _editUpdateUrl(context, ref),
        ),
      ]),

      ...group('Phát video', [
        choice(
          KtuberIcons.headphones,
          'Chế độ phát dưới nền',
          modes[settings.backgroundPlayMode]!,
          () => _showChoices(
            context,
            title: 'Chế độ phát dưới nền',
            choices: modes.entries.map((e) => (e.key, e.value)),
            current: settings.backgroundPlayMode,
            onSelected: notifier.setBackgroundPlayMode,
          ),
        ),
        choice(
          Icons.speed,
          'Tốc độ phát mặc định',
          '${settings.defaultPlaybackSpeed}×',
          () => _showChoices(
            context,
            title: 'Tốc độ phát mặc định',
            choices: SettingsStore.playbackSpeeds.map(
              (speed) => (speed, '$speed×'),
            ),
            current: settings.defaultPlaybackSpeed,
            onSelected: notifier.setDefaultPlaybackSpeed,
          ),
        ),
        SwitchListTile(
          title: const Text('Bật cử chỉ trình phát'),
          value: settings.gesturesEnabled,
          onChanged: notifier.setGesturesEnabled,
        ),
        SwitchListTile(
          title: const Text('Bỏ qua khoảng lặng (Skip Silence)'),
          subtitle: const Text(
            'Tự động rút ngắn đoạn im lặng khi phát âm thanh',
          ),
          value: settings.skipSilence,
          onChanged: notifier.setSkipSilence,
        ),
        choice(
          Icons.subtitles_outlined,
          'Phụ đề mặc định (cỡ chữ & độ mờ nền)',
          '${(settings.captionFontScale * 100).round()}% · ${(settings.captionBgOpacity * 100).round()}%',
          () => _captionDefaults(context),
        ),
        SwitchListTile(
          title: const Text('SponsorBlock'),
          subtitle: const Text(
            'Tra cứu đoạn tài trợ bằng tiền tố băm của mã video',
          ),
          value: settings.sponsorBlockEnabled,
          onChanged: notifier.setSponsorBlockEnabled,
        ),
        SwitchListTile(
          title: const Text('Tự động bỏ qua đoạn tài trợ'),
          value: settings.sponsorBlockAutoSkip,
          onChanged: settings.sponsorBlockEnabled
              ? notifier.setSponsorBlockAutoSkip
              : null,
        ),
        ListTile(
          enabled: settings.sponsorBlockEnabled,
          leading: Icon(KtuberIcons.filter, color: p.inkPrimary),
          title: const Text('Loại đoạn SponsorBlock'),
          subtitle: Text(
            '${settings.sponsorBlockCategories.length}/${SponsorSegment.categories.length} loại đang bật',
          ),
          trailing: Icon(
            KtuberIcons.chevronRight,
            color: p.inkSecondary,
            size: 18,
          ),
          onTap: settings.sponsorBlockEnabled
              ? () => _sponsorCategoriesDialog(context)
              : null,
        ),
      ]),
      ...group('Nội dung & Tập trung', [
        choice(
          KtuberIcons.globe,
          'Quốc gia / Vùng nội dung',
          SettingsStore.supportedCountries[settings.contentCountry] ??
              settings.contentCountry,
          () => _showChoices(
            context,
            title: 'Quốc gia / Vùng nội dung',
            choices: SettingsStore.supportedCountries.entries.map(
              (e) => (e.key, '${e.value} (${e.key})'),
            ),
            current: settings.contentCountry,
            onSelected: notifier.setContentCountry,
          ),
        ),
        choice(
          KtuberIcons.sleepTimer,
          'Nhắc nghỉ giải lao',
          settings.breakReminderMinutes <= 0
              ? 'Tắt'
              : 'Mỗi ${settings.breakReminderMinutes} phút',
          () => _showChoices(
            context,
            title: 'Nhắc nghỉ giải lao',
            choices: SettingsStore.breakReminderOptions.map(
              (m) => (m, m == 0 ? 'Tắt' : '$m phút'),
            ),
            current: settings.breakReminderMinutes,
            onSelected: notifier.setBreakReminderMinutes,
          ),
        ),
        SwitchListTile(
          title: const Text('Ẩn Shorts'),
          value: settings.hideShorts,
          onChanged: notifier.setHideShorts,
        ),
        SwitchListTile(
          title: const Text('Ẩn bình luận'),
          value: settings.hideComments,
          onChanged: notifier.setHideComments,
        ),
        SwitchListTile(
          title: const Text('Ẩn video đề xuất'),
          value: settings.hideRelatedVideos,
          onChanged: notifier.setHideRelatedVideos,
        ),
        SwitchListTile(
          title: const Text('Chế độ ẩn danh'),
          value: ref.watch(incognitoModeProvider),
          onChanged: (value) =>
              ref.read(incognitoModeProvider.notifier).state = value,
        ),
      ]),
      ...group('Sao lưu & Khôi phục dữ liệu', [
        ListTile(
          title: const Text('Xuất ra tệp'),
          subtitle: const Text(BackupRestoreService.fileName),
          onTap: _backupBusy
              ? null
              : () => _runBackup(
                  'Đã lưu ${BackupRestoreService.fileName}',
                  ref.read(backupRestoreServiceProvider).exportToFile,
                ),
        ),
        ListTile(
          title: const Text('Sao chép JSON'),
          onTap: _backupBusy
              ? null
              : () => _runBackup(
                  'Đã sao chép JSON sao lưu',
                  ref.read(backupRestoreServiceProvider).copyJson,
                ),
        ),
        ListTile(
          title: const Text('Khôi phục từ tệp đã lưu'),
          onTap: _backupBusy
              ? null
              : () => _runBackup('', () => _restoreBackup(fromFile: true)),
        ),
        ListTile(
          title: const Text('Khôi phục bằng cách dán JSON'),
          onTap: _backupBusy
              ? null
              : () => _runBackup('', () => _restoreBackup(fromFile: false)),
        ),
      ]),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Cài đặt',
          style: TextStyle(
            color: p.inkPrimary,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          key: const ValueKey('settings-scroll'),
          padding: const EdgeInsets.only(bottom: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: TextField(
                  onChanged: (value) => setState(() => _query = value),
                  decoration: const InputDecoration(
                    hintText: 'Tìm kiếm cài đặt',
                    prefixIcon: Icon(KtuberIcons.search),
                  ),
                ),
              ),
              ...groups,
              if (groups.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('Không tìm thấy cài đặt phù hợp'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
