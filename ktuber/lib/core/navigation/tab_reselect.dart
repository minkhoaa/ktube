import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final tabReselectCounterProvider = StateProvider.family<int, int>(
  (ref, tab) => 0,
);

void scrollToTopOnReselect(
  WidgetRef ref,
  int tab, [
  ScrollController? controller,
]) {
  ref.listen(tabReselectCounterProvider(tab), (_, _) {
    final scroll = controller ?? PrimaryScrollController.maybeOf(ref.context);
    if (scroll == null || !scroll.hasClients) return;
    scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  });
}
