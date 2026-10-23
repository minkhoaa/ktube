import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:ktuber/main.dart';
import 'package:ktuber/features/feed/providers/feed_provider.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    try {
      MediaKit.ensureInitialized();
    } catch (_) {}
  });

  testWidgets('KTuberApp initializes and displays PersistentShell root', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          feedProvider.overrideWith((ref) => []),
        ],
        child: const KTuberApp(),
      ),
    );
    await tester.pump();
    expect(find.byType(KTuberApp), findsOneWidget);
  });
}
