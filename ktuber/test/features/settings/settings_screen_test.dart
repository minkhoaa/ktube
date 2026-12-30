import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ktuber/features/settings/presentation/settings_screen.dart';

import 'package:ktuber/core/player/ktuber_player_service.dart';
import 'package:ktuber/core/storage/backup_restore_service.dart';
import 'package:ktuber/core/storage/settings_store.dart';
import 'package:ktuber/core/update/app_update_info.dart';
import 'package:ktuber/features/player/providers/player_provider.dart';
import 'package:ktuber/features/settings/presentation/widgets/app_update_dialog.dart';
import 'package:ktuber/features/settings/providers/app_update_provider.dart';
import 'package:ktuber/features/sound_effects/providers/equalizer_provider.dart';

class _Updates extends StateNotifier<AppUpdateState>
    implements AppUpdateNotifier {
  _Updates() : super(const AppUpdateState());

  void publish(AppUpdateState next) => state = next;
  void progress(double fraction) =>
      state = state.copyWith(downloadProgress: fraction);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemorySettings extends Fake implements SettingsStore {
  Map<String, Object?> values = {
    ...SettingsStore.defaults,
    'eqBands': const <double>[1, 1, 1, 1, 1],
  };

  @override
  Future<Map<String, Object?>> load() async => Map.unmodifiable(values);

  @override
  Future<Map<String, Object?>> save(Map<String, Object?> changes) async {
    values.addAll(changes);
    return load();
  }
}

class _RestoreFile extends Fake implements BackupRestoreService {
  _RestoreFile(this.store, this.restoredSettings);

  final _MemorySettings store;
  final Map<String, Object?> restoredSettings;

  @override
  Future<String> readBackupFile() async => 'backup B';

  @override
  Future<void> restoreJson(String input) async {
    expect(input, 'backup B');
    store.values = {...SettingsStore.defaults, ...restoredSettings};
  }
}

class _RecordingPlayer extends KtuberPlayerService {
  final applied = <(List<double>, int, int, int)>[];
  var _loudness = 0;

  @override
  Stream<Map<String, dynamic>> get effectStatus => const Stream.empty();

  @override
  void stageLoudnessBoost(int gain) => _loudness = gain;

  @override
  Future<void> setEqualizer(
    List<double> gainsDb, {
    int bassBoostStrength = 0,
    int virtualizerStrength = 0,
  }) async {
    applied.add((gainsDb, bassBoostStrength, virtualizerStrength, _loudness));
  }
}

void main() {
  testWidgets('only the update dialog rebuilds across APK progress frames', (
    t,
  ) async {
    final notifier = _Updates();
    await t.pumpWidget(
      ProviderScope(
        overrides: [appUpdateProvider.overrideWith((_) => notifier)],
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Kiểm tra cập nhật');
    await t.pumpAndSettle();

    final updateTile = find.widgetWithText(ListTile, 'Kiểm tra cập nhật');
    final appBar = find.byType(AppBar);
    const current = AppVersionInfo(versionName: '1.2', versionCode: 12);
    const release = AppUpdateManifest(
      versionName: '1.3',
      versionCode: 13,
      version: '1.3+13',
      apks: {},
    );
    notifier.publish(const AppUpdateState(currentVersion: current));
    await t.pump();
    expect(find.textContaining(current.displayLabel), findsOneWidget);
    notifier.publish(
      const AppUpdateState(
        status: AppUpdateStatus.available,
        currentVersion: current,
      ),
    );
    await t.pump();
    notifier.publish(
      const AppUpdateState(
        status: AppUpdateStatus.available,
        currentVersion: current,
        availableUpdate: release,
      ),
    );
    await t.pump();
    expect(find.textContaining('Có bản mới v1.3'), findsOneWidget);

    await t.tap(updateTile);
    await t.pumpAndSettle();
    notifier.publish(
      const AppUpdateState(
        status: AppUpdateStatus.downloading,
        currentVersion: current,
        availableUpdate: release,
        downloadProgress: .1,
      ),
    );
    await t.pump();
    expect(t.widget<ListTile>(updateTile).onTap, isNull);
    final settingsAppBar = t.widget<AppBar>(appBar);
    for (final progress in [20, 45, 90]) {
      notifier.progress(progress / 100);
      await t.pump(const Duration(milliseconds: 32));
      expect(find.text('Đang tải xuống... $progress%'), findsOneWidget);
      expect(t.widget<AppBar>(appBar), same(settingsAppBar));
    }
    notifier.publish(
      const AppUpdateState(
        status: AppUpdateStatus.upToDate,
        currentVersion: current,
      ),
    );
    await t.pump();
    expect(t.widget<AppBar>(appBar), isNot(same(settingsAppBar)));
    expect(t.widget<ListTile>(updateTile).onTap, isNotNull);
    expect(find.byType(AppUpdateDialog), findsOneWidget);
  });

  testWidgets(
    'restoring a backup replaces active EQ and syncs all effects before the next edit',
    (t) async {
      final store = _MemorySettings();
      final player = _RecordingPlayer();
      addTearDown(player.dispose);
      const bandsB = <double>[3, -4, 8, 2, -1];
      final backup = _RestoreFile(store, {
        'eqEnabled': true,
        'eqBands': bandsB,
        'bassBoostStrength': 720,
        'virtualizerStrength': 520,
        'loudnessGainMb': 360,
      });
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            settingsStoreProvider.overrideWithValue(store),
            backupRestoreServiceProvider.overrideWithValue(backup),
            ktuberPlayerServiceProvider.overrideWithValue(player),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      final container = ProviderScope.containerOf(
        t.element(find.byType(SettingsScreen)),
      );
      final eqA = container.read(equalizerProvider.notifier);
      await eqA.ready;
      expect(container.read(equalizerProvider).isEnabled, isFalse);
      expect(player.applied.last.$1, [0, 0, 0, 0, 0]);

      await t.enterText(find.byType(TextField), 'Khôi phục từ tệp');
      await t.pumpAndSettle();
      await t.tap(find.text('Khôi phục từ tệp đã lưu'));
      await t.pumpAndSettle();
      eqA.setGain(
        0,
        10,
      );
      await t.tap(find.text('Ghi đè'));
      await t.pumpAndSettle();
      expect(find.text('Đã khôi phục dữ liệu cục bộ'), findsOneWidget);

      final eqB = container.read(equalizerProvider.notifier);
      expect(eqB, isNot(same(eqA)));
      expect(container.read(equalizerProvider).isEnabled, isTrue);
      var (gains, bass, surround, loudness) = player.applied.last;
      expect(gains, bandsB);
      expect((bass, surround, loudness), (720, 520, 360));

      eqB.setGain(2, 1);
      (gains, bass, surround, loudness) = player.applied.last;
      expect(gains, [3, -4, 1, 2, -1]);
      expect((bass, surround, loudness), (720, 520, 360));
      await t.pump(const Duration(milliseconds: 260));
      final persisted = await store.load();
      expect(persisted['eqBands'], gains);
      expect(persisted['loudnessGainMb'], 360);
    },
  );

  testWidgets(
    'SettingsScreen renders appearance, playback, and storage sections',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: Scaffold(body: SettingsScreen())),
        ),
      );

      expect(find.text('Cài đặt'), findsOneWidget);
      expect(find.text('Giao diện & Chủ đề'), findsOneWidget);
      expect(find.text('Chất lượng phát mặc định'), findsOneWidget);
      expect(find.text('Ưu tiên lồng tiếng Tiếng Việt'), findsOneWidget);
      expect(find.text('Xóa bộ nhớ đệm (Cache)'), findsOneWidget);
    },
  );
}
