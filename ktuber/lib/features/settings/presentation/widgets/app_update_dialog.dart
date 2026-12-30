import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/yt_theme.dart';
import '../../providers/app_update_provider.dart';

Future<void> showAppUpdateDialog(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  final update = container.read(appUpdateProvider);
  final manifest = update.availableUpdate;
  final current = update.currentVersion;
  final forced =
      manifest != null &&
      current != null &&
      manifest.isForcedFor(current.versionCode);
  return showDialog<void>(
    context: context,
    barrierDismissible: !forced,
    builder: (_) => const AppUpdateDialog(),
  );
}

class AppUpdateDialog extends ConsumerStatefulWidget {
  const AppUpdateDialog({super.key});

  @override
  ConsumerState<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends ConsumerState<AppUpdateDialog>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(appUpdateProvider.notifier).resumeInstallIfPermissionGranted();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final update = ref.watch(appUpdateProvider);
    final notifier = ref.read(appUpdateProvider.notifier);
    final manifest = update.availableUpdate;
    final asset = update.selectedAsset;
    final current = update.currentVersion;
    final forced =
        manifest != null &&
        current != null &&
        manifest.isForcedFor(current.versionCode);

    return PopScope(
      canPop: !forced && !update.isBusy,
      child: AlertDialog(
        scrollable: true,
        title: Row(
          children: [
            Icon(
              KtuberIcons.update,
              color: p.navActiveIcon,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                manifest != null
                    ? 'Bản cập nhật mới v${manifest.versionName}'
                    : 'Cập nhật KTuber',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (forced) ...[
              Text(
                'Bắt buộc cập nhật để tiếp tục sử dụng.',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: p.warning,
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (current != null && manifest != null)
              Text(
                '${current.displayLabel} → v${manifest.versionName} (build ${manifest.versionCode})',
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            if (asset != null) ...[
              const SizedBox(height: 4),
              Text(
                [
                  'Gói phù hợp: ${asset.abi}',
                  if (asset.formattedSize != null) asset.formattedSize!,
                ].join(' · '),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 10),
            const Text(
              'Cài đè trực tiếp — giữ nguyên đăng nhập Google, lịch sử xem, danh sách phát và cài đặt.',
              style: TextStyle(fontSize: 13),
            ),
            if (manifest?.changelog?.isNotEmpty == true) ...[
              const SizedBox(height: 12),
              const Text(
                'Có gì mới:',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                manifest!.changelog!,
                style: const TextStyle(fontSize: 13, height: 1.35),
              ),
            ],
            if (update.status == AppUpdateStatus.downloading ||
                update.status == AppUpdateStatus.verifying) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(
                value: update.status == AppUpdateStatus.verifying
                    ? null
                    : (update.downloadProgress > 0
                          ? update.downloadProgress
                          : null),
                color: p.actionBg,
                backgroundColor: p.surfaceTonal,
                borderRadius: BorderRadius.circular(999),
              ),
              const SizedBox(height: 8),
              Text(
                update.status == AppUpdateStatus.verifying
                    ? 'Đang xác minh chữ ký SHA-256...'
                    : 'Đang tải xuống... ${(update.downloadProgress * 100).round()}%',
                style: const TextStyle(fontSize: 12),
              ),
            ],
            if (update.status == AppUpdateStatus.needsInstallPermission) ...[
              const SizedBox(height: 12),
              Text(
                'Android yêu cầu cấp quyền "Cài đặt ứng dụng không xác định" cho KTuber (chỉ cần bật 1 lần). Hãy mở Cài đặt để bật rồi quay lại ứng dụng.',
                style: TextStyle(fontSize: 13, color: p.warning),
              ),
            ],
            if (update.status == AppUpdateStatus.error &&
                update.errorMessage != null) ...[
              const SizedBox(height: 12),
              Text(
                update.errorMessage!,
                style: TextStyle(fontSize: 13, color: p.danger),
              ),
            ],
          ],
        ),
        actions: [
          if (update.status == AppUpdateStatus.downloading)
            TextButton(
              onPressed: notifier.cancelDownload,
              child: const Text('Hủy tải'),
            ),
          if (!forced && !update.isBusy)
            TextButton(
              onPressed: () {
                notifier.dismiss();
                Navigator.pop(context);
              },
              child: const Text('Để sau'),
            ),
          if (update.status == AppUpdateStatus.needsInstallPermission) ...[
            TextButton(
              onPressed: notifier.openInstallPermissionSettings,
              child: const Text('Mở Cài đặt quyền'),
            ),
            FilledButton(
              onPressed: notifier.retryInstallDownloadedApk,
              child: const Text('Cài đặt lại'),
            ),
          ] else if (update.status == AppUpdateStatus.readyToInstall &&
              update.downloadedApkPath != null)
            FilledButton(
              onPressed: notifier.retryInstallDownloadedApk,
              child: const Text('Mở trình cài đặt'),
            )
          else if (manifest != null && asset != null)
            FilledButton(
              onPressed: update.isBusy ? null : notifier.downloadAndInstall,
              child: Text(
                update.status == AppUpdateStatus.error
                    ? 'Thử tải lại'
                    : 'Cập nhật ngay',
              ),
            ),
        ],
      ),
    );
  }
}
