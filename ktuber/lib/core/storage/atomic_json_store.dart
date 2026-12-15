import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show MissingPluginException;
import 'package:path_provider/path_provider.dart';

typedef DirectoryProvider = Future<Directory> Function();

/// Transactions reload the committed snapshot under a shared, per-name lock.
/// This also covers overlapping provider instances in the app isolate.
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
  bool _unreadable = false;
  T? _memory;

  Future<T> read() => _transaction(null);

  Future<T> update(
    T Function(T) change, {
    Future<void> Function(File, T)? afterCommit,
  }) => _transaction(change, afterCommit);

  Future<T> _transaction(
    T Function(T)? change, [
    Future<void> Function(File, T)? afterCommit,
  ]) async {
    final prior = _pending[fileName];
    final done = Completer<void>();
    _pending[fileName] = done.future;
    try {
      if (prior != null) await prior;
      File? file;
      T current;
      try {
        if (_memory == null) {
          try {
            file = File('${(await _directory()).path}/$fileName');
          } on MissingPluginException {
            _memory = defaults();
          }
        }
        if (file == null) {
          current = _memory!;
        } else {
          String? content;
          try {
            content = await file.readAsString();
          } on PathNotFoundException {
            // A missing store is not corruption. Do not follow broken links.
            if (await FileSystemEntity.isLink(file.path)) rethrow;
          }
          current = content == null ? defaults() : decode(jsonDecode(content));
          if (content != null) _unreadable = false;
        }
      } catch (_) {
        _unreadable = true;
        current = defaults();
      }
      if (change == null) return current;
      if (_unreadable) {
        throw FileSystemException(
          'Unreadable JSON store',
          file?.path ?? fileName,
        );
      }
      final next = change(current);
      if (file == null) {
        _memory = next;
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
        await temp.rename(file.path);
      } catch (_) {
        await temp.delete().catchError((_) => temp);
        rethrow;
      }
      await afterCommit?.call(file, next);
      return next;
    } finally {
      if (identical(_pending[fileName], done.future)) _pending.remove(fileName);
      done.complete();
    }
  }
}
