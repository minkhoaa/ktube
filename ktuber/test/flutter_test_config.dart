import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Resolve the JSON stores' in-memory fallback inside the widget test clock.
  setUp(() {
    // Secure storage has no host plugin under flutter_test. Back it with an
    // empty in-memory store so eager auth restore completes on the test clock.
    final secureStore = <String, String>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async {
            final args = (call.arguments as Map?)?.cast<String, Object?>();
            final key = args?['key'] as String?;
            switch (call.method) {
              case 'write':
                final value = args?['value'] as String?;
                if (key != null && value != null) secureStore[key] = value;
                return null;
              case 'read':
                return secureStore[key];
              case 'delete':
                secureStore.remove(key);
                return null;
              case 'deleteAll':
                secureStore.clear();
                return null;
              case 'readAll':
                return Map<String, String>.of(secureStore);
              case 'containsKey':
                return secureStore.containsKey(key);
            }
            throw MissingPluginException();
          },
        );
    // Keep missing system methods on the widget test clock, like path_provider.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ktuber/system_player'),
          (_) async => throw MissingPluginException(),
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async {
            if (call.method == 'getTemporaryDirectory' ||
                call.method == 'getApplicationSupportDirectory') {
              return Directory.systemTemp.path;
            }
            throw MissingPluginException();
          },
        );
  });
  await testMain();
}
