import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show MissingPluginException;
import 'package:path_provider/path_provider.dart';

typedef DirectoryProvider = Future<Directory> Function();

class AtomicJsonStore<T extends Object> {
  AtomicJsonStore(
    this.fileName, {
    required this.defaults,
    required this.decode,
    required this.encode,
    DirectoryProvider? directoryProvider,
  }) : _directory = directoryProvider ?? getApplicationDocumentsDirectory;

  final String fileName;
  final T Function() defaults;
  final T Function(dynamic) decode;
  final Object Function(T) encode;
  final DirectoryProvider _directory;
  static final _pending = <String, Future<void>>{};
  static final _replacementVersions = <String, int>{};
  int? _snapshotVersion;
  bool _unreadable = false;
  T? _memory;
  T? _cachedSnapshot;

  Future<T> read() => _runTransaction(null);

  AtomicJsonReplacement replacement(Object json) {
    final next = decode(json);
    final data = jsonEncode(encode(next));
    return AtomicJsonReplacement._(fileName, () async {
      File? file;
      if (_memory == null) {
        try {
          file = File('${(await _directory()).path}/$fileName');
        } on MissingPluginException {
          file = null;
        }
      }
      return _StagedReplacement(file, data, () {
        if (file == null) _memory = next;
        _unreadable = false;
        _cachedSnapshot = next;
        _snapshotVersion = _replacementVersions[fileName];
      });
    });
  }

  static Future<void> _restoreTail = Future.value();
  static Future<void> _withRestoreLock(Future<void> Function() action) async {
    final prior = _restoreTail;
    final done = Completer<void>();
    _restoreTail = done.future;
    try {
      await prior;
      await action();
    } finally {
      done.complete();
    }
  }

  static Future<void> recoverPendingRestore(Directory directory) =>
      _withRestoreLock(_RestoreJournal(directory).recover);

  static Future<void> replaceAll(List<AtomicJsonReplacement> batch) async {
    final names = batch.map((item) => item._fileName).toSet();
    if (names.length != batch.length) throw ArgumentError('Duplicate store');
    final prior = [for (final name in names) ?_pending[name]];
    final done = Completer<void>();
    for (final name in names) {
      _pending[name] = done.future;
    }
    final staged = <_StagedReplacement>[];
    try {
      await Future.wait(prior);
      for (final item in batch) {
        staged.add(await item._prepare());
      }
      for (final name in names) {
        _replacementVersions.update(name, (v) => v + 1, ifAbsent: () => 1);
      }
      final disk = staged.where((item) => item.file != null).toList();
      if (disk.isNotEmpty) {
        final directory = disk.first.file!.parent;
        if (disk.any((item) => item.file!.parent.path != directory.path)) {
          throw ArgumentError('Restore targets must share a directory');
        }
        await _withRestoreLock(() => _RestoreJournal(directory).commit(disk));
      }
      for (final item in staged) {
        item.publish();
      }
    } finally {
      for (final name in names) {
        if (identical(_pending[name], done.future)) _pending.remove(name);
      }
      done.complete();
    }
  }

  Future<T> update(
    T Function(T) change, {
    Future<void> Function(File, T)? afterCommit,
    bool useCached = false,
    bool Function()? canCommit,
  }) => _runTransaction(change, afterCommit, useCached, canCommit);

  Future<T> _runTransaction(
    T Function(T)? change, [
    Future<void> Function(File, T)? afterCommit,
    bool useCached = false,
    bool Function()? canCommit,
  ]) async {
    final prior = _pending[fileName];
    final done = Completer<void>();
    _pending[fileName] = done.future;
    try {
      if (prior != null) await prior;
      File? file;
      T current;
      var recovering = false;
      try {
        if (_memory == null) {
          try {
            file = File('${(await _directory()).path}/$fileName');
            if (_cachedSnapshot == null ||
                _snapshotVersion != _replacementVersions[fileName]) {
              recovering = true;
              await recoverPendingRestore(file.parent);
              recovering = false;
            }
          } on MissingPluginException {
            _memory = defaults();
          }
        }
        if (file == null) {
          current = _memory!;
        } else if (useCached &&
            _cachedSnapshot != null &&
            !_unreadable &&
            _snapshotVersion == _replacementVersions[fileName]) {
          current = _cachedSnapshot!;
        } else {
          String? content;
          try {
            content = await file.readAsString();
          } on PathNotFoundException {
            if (await FileSystemEntity.isLink(file.path)) rethrow;
          }
          current = content == null ? defaults() : decode(jsonDecode(content));
          if (content != null) _unreadable = false;
          _cachedSnapshot = current;
          _snapshotVersion = _replacementVersions[fileName];
        }
      } catch (_) {
        if (recovering) rethrow;
        _unreadable = true;
        current = defaults();
      }
      if (change == null || canCommit?.call() == false) return current;
      if (_unreadable) {
        throw FileSystemException(
          'Unreadable JSON store',
          file?.path ?? fileName,
        );
      }
      final next = change(current);
      if (file == null) {
        _memory = next;
        _cachedSnapshot = next;
        return next;
      }

      final data = jsonEncode(encode(next));
      await file.parent.create(recursive: true);
      final temp = File(
        '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await temp.create(exclusive: true);
      try {
        await temp.writeAsString(data, flush: true);
        if (canCommit == null) {
          await temp.rename(file.path);
        } else if (canCommit()) {
          temp.renameSync(file.path);
        } else {
          await temp.delete();
          return current;
        }
      } catch (_) {
        await temp.delete().catchError((_) => temp);
        rethrow;
      }
      _cachedSnapshot = next;
      await afterCommit?.call(file, next);
      return next;
    } finally {
      if (identical(_pending[fileName], done.future)) _pending.remove(fileName);
      done.complete();
    }
  }
}

class AtomicJsonReplacement {
  const AtomicJsonReplacement._(this._fileName, this._prepare);
  final String _fileName;
  final Future<_StagedReplacement> Function() _prepare;
}

class _StagedReplacement {
  _StagedReplacement(this.file, this.data, this.publish);
  final File? file;
  final String data;
  final void Function() publish;
}

class _RestoreEntry {
  _RestoreEntry(this.target, this.staged, this.backup);
  final File target, staged;
  final File? backup;

  Map<String, String?> toJson() => {
    'target': target.uri.pathSegments.last,
    'staged': staged.uri.pathSegments.last,
    'backup': backup?.uri.pathSegments.last,
  };

  static Future<void> remove(File file) async {
    try {
      await file.delete();
    } on PathNotFoundException {
      return;
    }
  }

  Future<void> rollback() async {
    if (await staged.exists()) return;
    final old = backup;
    if (old == null) {
      await remove(target);
    } else if (await old.exists()) {
      await old.rename(target.path);
    } else if (!await target.exists()) {
      throw FileSystemException('Missing restore backup', old.path);
    }
  }
}

class _RestoreJournal {
  _RestoreJournal(this.directory);
  static final _storeName = RegExp(r'^[\w-]+\.json$');
  final Directory directory;
  late final marker = File('${directory.path}/.restore_journal.json');
  late final temp = File('${marker.path}.tmp');

  Future<void> _writeJournalPhase(
    String phase,
    List<_RestoreEntry> files,
  ) async {
    await temp.create(exclusive: true);
    await temp.writeAsString(
      jsonEncode({'phase': phase, 'files': files}),
      flush: true,
    );
    await temp.rename(marker.path);
  }

  Future<void> commit(List<_StagedReplacement> changes) async {
    await recover();
    await directory.create(recursive: true);
    final files = <_RestoreEntry>[];
    final suffix = DateTime.now().microsecondsSinceEpoch;
    for (final change in changes) {
      final target = change.file!;
      if (!_storeName.hasMatch(target.uri.pathSegments.last)) {
        throw ArgumentError('Invalid restore filename');
      }
      final type = await FileSystemEntity.type(target.path, followLinks: false);
      if (type != FileSystemEntityType.file &&
          type != FileSystemEntityType.notFound) {
        throw FileSystemException('Invalid restore target', target.path);
      }
      files.add(
        _RestoreEntry(
          target,
          File('${target.path}.$suffix.tmp'),
          type == FileSystemEntityType.file
              ? File('${target.path}.$suffix.rollback')
              : null,
        ),
      );
    }
    try {
      await _writeJournalPhase('preparing', files);
      for (final (i, entry) in files.indexed) {
        if (entry.backup case final backup?) {
          await backup.create(exclusive: true);
          await backup.writeAsBytes(
            await entry.target.readAsBytes(),
            flush: true,
          );
        }
        await entry.staged.create(exclusive: true);
        await entry.staged.writeAsString(changes[i].data, flush: true);
      }
      await _writeJournalPhase('committing', files);
      for (final entry in files) {
        await entry.staged.rename(entry.target.path);
      }
      await _writeJournalPhase('committed', files);
    } finally {
      await recover();
    }
  }

  Future<void> recover() async {
    if (await temp.exists()) await _RestoreEntry.remove(temp);
    if (!await marker.exists()) return;
    final record = jsonDecode(await marker.readAsString()) as Map;
    final phase = record['phase'];
    if (!const {'preparing', 'committing', 'committed'}.contains(phase)) {
      throw const FormatException('Invalid restore phase');
    }
    final files = <_RestoreEntry>[];
    final names = <String>{};
    for (final row in record['files'] as List) {
      final name = row['target'] as String;
      final staged = row['staged'] as String;
      final backup = row['backup'] as String?;
      if (!_storeName.hasMatch(name) ||
          !names.add(name) ||
          !staged.startsWith('$name.') ||
          !RegExp(r'^\d+\.tmp$').hasMatch(staged.substring(name.length + 1)) ||
          backup != null &&
              backup != '${staged.substring(0, staged.length - 4)}.rollback') {
        throw const FormatException('Invalid restore entry');
      }
      files.add(
        _RestoreEntry(
          File('${directory.path}/$name'),
          File('${directory.path}/$staged'),
          backup == null ? null : File('${directory.path}/$backup'),
        ),
      );
    }
    if (phase == 'committing') {
      for (final entry in files.reversed) {
        await entry.rollback();
      }
    }
    for (final entry in files) {
      await _RestoreEntry.remove(entry.staged);
      if (entry.backup case final backup?) await _RestoreEntry.remove(backup);
    }
    await marker.delete();
    for (final name in names) {
      AtomicJsonStore._replacementVersions.update(
        name,
        (v) => v + 1,
        ifAbsent: () => 1,
      );
    }
  }
}
