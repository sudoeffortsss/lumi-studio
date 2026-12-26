import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

/// Tracks online/offline transitions and fires [onReconnect] the moment
/// connectivity returns.
///
/// Two jobs: (1) drive a passive offline banner so the user knows writes
/// are deferred; (2) flush queued writes (the quiz-result outbox) on
/// reconnect instead of waiting for the next cold boot.
///
/// NOTE: connectivity_plus reports interface state (wifi/cellular/none),
/// NOT true reachability — a captive portal reads as "online". So this is
/// only a hint for WHEN to re-attempt; the per-request catch handling in
/// ApiClient remains the source of truth for an individual call.
class ConnectivityNotifier extends ChangeNotifier {
  ConnectivityNotifier({VoidCallback? onReconnect})
      : _onReconnect = onReconnect {
    _init();
  }

  final VoidCallback? _onReconnect;
  final Connectivity _connectivity = Connectivity();
  StreamSubscription<List<ConnectivityResult>>? _sub;

  // Optimistic until the first check resolves — never block the UI on a
  // false-offline at launch.
  bool _online = true;
  bool get isOnline => _online;

  Future<void> _init() async {
    try {
      _apply(await _connectivity.checkConnectivity());
    } catch (_) {
      // Assume online; the stream below corrects us.
    }
    _sub = _connectivity.onConnectivityChanged.listen(_apply);
  }

  void _apply(List<ConnectivityResult> results) {
    final online = results.any((r) => r != ConnectivityResult.none);
    if (online == _online) return;
    final wasOffline = !_online;
    _online = online;
    notifyListeners();
    if (online && wasOffline) {
      _onReconnect?.call();
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
