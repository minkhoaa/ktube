import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/features/feed/presentation/widgets/pagination.dart';

Future<ScrollController> _showList(
  WidgetTester tester,
  VoidCallback onMore, {
  int itemCount = 60,
  Axis scrollDirection = Axis.vertical,
}) async {
  final controller = ScrollController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: PageScroll(
        onMore: onMore,
        child: ListView.builder(
          controller: controller,
          scrollDirection: scrollDirection,
          itemExtent: 500,
          itemCount: itemCount,
          itemBuilder: (_, index) => Text('Card $index'),
        ),
      ),
    ),
  );
  return controller;
}

void main() {
  testWidgets('Long lists load within 1200 pixels of the end', (tester) async {
    var calls = 0;
    final controller = await _showList(tester, () => calls++);
    final position = controller.position;
    position.jumpTo(position.maxScrollExtent * .8);
    expect(calls, 0);
    position.jumpTo(position.maxScrollExtent - 1201);
    expect(calls, 0);
    position.jumpTo(position.maxScrollExtent - 1200);
    expect(calls, greaterThan(0));
  });

  testWidgets('Short lists use the last quarter of their scroll extent', (
    tester,
  ) async {
    var calls = 0;
    final controller = await _showList(tester, () => calls++, itemCount: 5);
    final position = controller.position;
    final lookahead = position.maxScrollExtent * .25;
    position.jumpTo(position.maxScrollExtent - lookahead - 1);
    expect(calls, 0);
    position.jumpTo(position.maxScrollExtent - lookahead);
    expect(calls, greaterThan(0));
  });

  testWidgets('Bottom overscroll and scroll end request another page', (
    tester,
  ) async {
    var calls = 0;
    final controller = await _showList(tester, () => calls++);
    final context = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .notificationContext!;
    final position = controller.position;
    final bottom = position.copyWith(pixels: position.maxScrollExtent);
    OverscrollNotification(
      metrics: bottom,
      context: context,
      overscroll: -40,
    ).dispatch(context);
    expect(calls, 0);
    OverscrollNotification(
      metrics: bottom,
      context: context,
      overscroll: 40,
    ).dispatch(context);
    expect(calls, 1);
    ScrollEndNotification(metrics: bottom, context: context).dispatch(context);
    expect(calls, 2);
  });

  testWidgets('Upward updates away from the bottom do not request a page', (
    tester,
  ) async {
    var calls = 0;
    final controller = await _showList(tester, () => calls++);
    final context = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .notificationContext!;
    final position = controller.position;
    for (final remaining in [900.0, 1400.0]) {
      ScrollUpdateNotification(
        metrics: position.copyWith(
          pixels: position.maxScrollExtent - remaining,
        ),
        context: context,
        scrollDelta: -20,
      ).dispatch(context);
    }
    expect(calls, 0);
    ScrollUpdateNotification(
      metrics: position.copyWith(pixels: position.maxScrollExtent - 600),
      context: context,
      scrollDelta: 0,
    ).dispatch(context);
    expect(calls, 1);
  });

  testWidgets('Horizontal scrolling cannot trigger pagination', (tester) async {
    var calls = 0;
    final controller = await _showList(
      tester,
      () => calls++,
      scrollDirection: Axis.horizontal,
    );
    controller.jumpTo(controller.position.maxScrollExtent);
    expect(calls, 0);
  });
}
