import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/storage/atomic_json_store.dart';

const names = [
  'ktuber_settings.json',
  'playlists_registry.json',
  'subscriptions_registry.json',
  'watch_history.json',
];

AtomicJsonStore<int> open(Directory dir, String name) => AtomicJsonStore(
  name,
  directoryProvider: () async => dir,
  defaults: () => 0,
  decode: (json) => json as int,
  encode: (value) => value,
);

class _Intercepted implements File {
  _Intercepted(this.file, this.before, this.after);
  final File file;
  final void Function() before, after;
  @override
  String get path => file.path;
  @override
  Uri get uri => file.uri;
  @override
  Directory get parent => file.parent;
  @override
  Future<File> create({bool recursive = false, bool exclusive = false}) =>
      file.create(recursive: recursive, exclusive: exclusive);
  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    dynamic encoding,
    bool flush = false,
  }) => file.writeAsString(contents, mode: mode, flush: flush);
  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) => file.writeAsBytes(bytes, mode: mode, flush: flush);
  @override
  Future<bool> exists() => file.exists();
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      file.delete(recursive: recursive);
  @override
  Future<File> rename(String newPath) async {
    before();
    final result = await file.rename(newPath);
    after();
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _crash((String, int, bool, SendPort) args) async {
  final (path, stop, recovering, port) = args;
  final dir = Directory(path);
  var count = 0;
  void interrupt() {
    if (count == stop) Isolate.exit(port, 'interrupted');
  }

  await IOOverrides.runZoned(
    () async {
      if (recovering) {
        await open(dir, names.first).read();
      } else {
        await AtomicJsonStore.replaceAll([
          for (final name in names) open(dir, name).replacement(2),
        ]);
      }
      port.send('unexpected completion');
    },
    fseGetType: (path, followLinks) => Zone.root.run(
      () => FileSystemEntity.type(path, followLinks: followLinks),
    ),
    createFile: (path) {
      final file = Zone.root.run(() => File(path));
      if (!path.endsWith(recovering ? '.rollback' : '.tmp') ||
          path.contains('.restore_journal')) {
        return file;
      }
      return _Intercepted(file, interrupt, () {
        count++;
        interrupt();
      });
    },
  );
}

Future<void> interrupt(Directory dir, int stop, {bool recovery = false}) async {
  final port = ReceivePort();
  try {
    await Isolate.spawn(
      _crash,
      (dir.path, stop, recovery, port.sendPort),
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    expect(
      await port.first.timeout(const Duration(seconds: 10)),
      'interrupted',
    );
  } finally {
    port.close();
  }
}

void main() {
  for (var stop = 0; stop <= names.length; stop++) {
    test('fresh stores recover after $stop committed renames', () async {
      final dir = await Directory.systemTemp.createTemp('ktuber_restore');
      addTearDown(() => dir.delete(recursive: true));
      for (final name in names) {
        await open(dir, name).update((_) => 1);
      }
      await interrupt(dir, stop);
      expect(File('${dir.path}/.restore_journal.json').existsSync(), isTrue);
      if (stop == 2) await interrupt(dir, 1, recovery: true);
      for (var i = 0; i < 2; i++) {
        final values = await Future.wait([
          for (final name in names) open(dir, name).read(),
        ]);
        expect(values, everyElement(1));
      }
      expect(
        dir.listSync().map((f) => f.uri.pathSegments.last),
        unorderedEquals(names),
      );
    });
  }

  test(
    'a thrown third rename rolls back the first two before returning',
    () async {
      final dir = await Directory.systemTemp.createTemp('ktuber_rollback');
      addTearDown(() => dir.delete(recursive: true));
      for (final name in names) {
        await open(dir, name).update((_) => 1);
      }
      await expectLater(
        IOOverrides.runZoned(
          () => AtomicJsonStore.replaceAll([
            for (final name in names) open(dir, name).replacement(2),
          ]),
          fseGetType: (path, followLinks) => Zone.root.run(
            () => FileSystemEntity.type(path, followLinks: followLinks),
          ),
          createFile: (path) {
            final file = Zone.root.run(() => File(path));
            if (path.endsWith('.tmp') && path.contains(names[2])) {
              return _Intercepted(
                file,
                () => throw const FileSystemException('blocked'),
                () {},
              );
            }
            return file;
          },
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        dir.listSync().map((f) => f.uri.pathSegments.last),
        unorderedEquals(names),
      );
      for (final name in names) {
        expect(await File('${dir.path}/$name').readAsString(), '1');
      }
    },
  );

  test('rollback removes targets that did not exist before restore', () async {
    final dir = await Directory.systemTemp.createTemp('ktuber_new_restore');
    addTearDown(() => dir.delete(recursive: true));
    await interrupt(dir, 3);
    expect(await open(dir, names.last).read(), 0);
    expect(dir.listSync(), isEmpty);
  });
}
