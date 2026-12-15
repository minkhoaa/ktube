import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Resolve the JSON stores' in-memory fallback inside the widget test clock.
  setUp(() {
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
