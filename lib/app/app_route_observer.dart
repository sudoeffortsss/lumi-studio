import 'package:flutter/widgets.dart';

/// App-wide observer of top-level page routes, registered on
/// `MaterialApp.navigatorObservers` in main.dart.
///
/// `_MainShellState` subscribes to it as a [RouteAware] so the one-time
/// feedback wall can re-arm the moment a route pushed OVER MainShell — the
/// result page (FullLookScreen) — is popped back to it. That delivers
/// "exit the result page -> wall", regardless of which tab the shell settles
/// on and regardless of how the result page was left (Go home push-and-remove
/// OR a plain back pop). It complements the mount + entitlement-listener
/// arming paths already in MainShell.
final RouteObserver<PageRoute<dynamic>> appRouteObserver =
    RouteObserver<PageRoute<dynamic>>();
