import 'package:flutter/material.dart';

/// One-shot cap-hit snackbar with strict dedup.
///
/// Flutter's [ScaffoldMessenger] queues SnackBars by default — rapid
/// `showSnackBar` calls play back-to-back, each for its full duration.
/// In the cap-hit path that meant: user mashes a template tile 10 times
/// in 2 seconds, the gate fires `daily_cap_hit` 10 times, 10 snackbars
/// queue up, and the user sees the "today's quota used up" message
/// continue popping for ~30 seconds AFTER they've stopped tapping.
/// (Caught 2026-05-14 in sandbox stress test.)
///
/// This helper clears the current snackbar AND drains the queue before
/// pushing the new one, so cap-hit messages collapse to a single
/// always-current banner regardless of tap rate.
///
/// Use this anywhere a cap-hit / period-cap snackbar is shown:
///   - `try_on_selfie_screen.dart` (tap-site `open()`, `_bailIfBlocked`,
///     `_continue`)
///   - `full_look_screen.dart` (`didChangeDependencies` failure-routing)
///
/// Do NOT use this for the success / share / save / generic-error
/// snackbars — those are user-initiated and shouldn't be debounced.
void showCapHitSnackBar(
  BuildContext context,
  String message, {
  Duration duration = const Duration(seconds: 3),
}) {
  final messenger = ScaffoldMessenger.of(context);
  // clearSnackBars > removeCurrentSnackBar: the former also drains
  // pending entries; the latter only removes the visible one,
  // leaving queued ones to play next.
  messenger.clearSnackBars();
  messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      duration: duration,
    ),
  );
}
