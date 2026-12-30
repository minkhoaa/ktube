import 'package:flutter/material.dart';

Future<SnackBarClosedReason> showDockAwareSnackBar(
  BuildContext context,
  Widget content, {
  SnackBarAction? action,
  Duration duration = const Duration(seconds: 4),
  bool replace = false,
}) {
  final messenger = ScaffoldMessenger.of(context);
  if (replace) messenger.removeCurrentSnackBar();
  return messenger
      .showSnackBar(
        SnackBar(
          content: content,
          action: action,
          duration: duration,
          persist: false,
          behavior: SnackBarBehavior.floating,
        ),
      )
      .closed;
}
