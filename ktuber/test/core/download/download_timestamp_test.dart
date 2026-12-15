import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/download/download_task.dart';
import 'package:ktuber/core/storage/downloads_store.dart';
import 'package:ktuber/features/library/presentation/downloads_screen.dart';

DownloadTask _task(String id, {DateTime? createdAt}) => DownloadTask(
  id: id,
  videoId: 'v_A-b',
  title: 'Downloaded',
  quality: '720p',
  createdAt: createdAt,
);

DownloadTask _reopen(DownloadTask task) => DownloadTask.fromMap(
  jsonDecode(jsonEncode(task.toMap())) as Map<String, dynamic>,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const older = 'dl_v_A-b_22_1735689600000';
  const newer = 'dl_v_A-b_22_1735776000000';
  test(
    'real registry orders two newly created tasks without a date override',
    () async {
      final store = LocalDownloadsStore();
      await store.saveDownload(_task(older));
      await store.saveDownload(_task(newer));
      expect((await store.getAllDownloads()).map((t) => t.id), [newer, older]);
    },
  );

  test('service timestamps survive progress updates and JSON roundtrips', () {
    final task = _task(older);
    final progress = task.copyWith(downloadedBytes: 42);
    for (final value in [task, progress, _reopen(progress)]) {
      expect(value.createdAt?.millisecondsSinceEpoch, 1735689600000);
      expect(value.createdAt?.toUtc(), DateTime.utc(2025, 1, 1));
    }
  });

  test('valid prior timestamps always win over task IDs', () {
    for (final date in [
      DateTime.utc(2023, 1, 2, 3, 4, 5, 6, 7),
      DateTime(2024, 4, 10),
    ]) {
      final task = _reopen(_task(newer, createdAt: date));
      expect(task.createdAt, date);
      expect(
        task.copyWith(downloadedBytes: 1).toMap()['createdAt'],
        date.toIso8601String(),
      );
    }
  });

  test(
    'missing or malformed timestamps are recovered only for valid task IDs',
    () async {
      for (final raw in [null, 'invalid', 123]) {
        final recovered = DownloadTask.fromMap({
          ..._task(older).toMap(),
          'createdAt': raw,
        });
        expect(recovered.createdAt?.millisecondsSinceEpoch, 1735689600000);
        final unknown = DownloadTask.fromMap({
          ..._task('legacy_22_1735689600000').toMap(),
          'createdAt': raw,
        });
        expect(
          _reopen(unknown.copyWith(downloadedBytes: 1)).toMap()['createdAt'],
          isNull,
        );
        final store = LocalDownloadsStore();
        await store.saveDownload(unknown);
        await store.saveDownload(recovered);
        expect((await store.getAllDownloads()).map((e) => e.id), [
          older,
          unknown.id,
        ]);
      }
    },
  );

  test(
    'undated legacy IDs never invent timestamps even with lookalike suffixes',
    () {
      for (final id in [
        'misc',
        'dl_other_22_1735689600000',
        'dl_v_A-b_x_1735689600000',
        'dl_v_A-b_22_1735689600000_extra',
        'dl_v_A-b_22_5',
      ]) {
        final legacy = _task(id).toMap()..remove('createdAt');
        final task = DownloadTask.fromMap(legacy);
        expect(task.createdAt, isNull);
        expect(_reopen(task).createdAt, isNull);
      }
    },
  );

  test(
    'tied and undated rows have a stable order regardless of insertion order',
    () async {
      final tied = DateTime.utc(2025);
      final tasks = [
        _task('undated-z'),
        _task('tied-b', createdAt: tied),
        _task('undated-a'),
        _task('tied-a', createdAt: tied),
      ];
      for (final order in [tasks, tasks.reversed]) {
        final store = LocalDownloadsStore();
        for (final task in order) {
          await store.saveDownload(task);
        }
        expect((await store.getAllDownloads()).map((e) => e.id), [
          'tied-a',
          'tied-b',
          'undated-a',
          'undated-z',
        ]);
      }
    },
  );

  testWidgets('undated legacy downloads are not labeled today', (t) async {
    final store = LocalDownloadsStore();
    await t.runAsync(() => store.saveDownload(_task('legacy')));
    await t.pumpWidget(
      ProviderScope(
        overrides: [downloadsStoreProvider.overrideWithValue(store)],
        child: const MaterialApp(home: DownloadsScreen()),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Hôm nay'), findsNothing);
    expect(find.text('Không rõ ngày'), findsOneWidget);
    expect(find.text('Downloaded'), findsOneWidget);
  });
}
