import 'dart:js_interop';

import 'package:flutter/widgets.dart';

@JS('window.innerWidth')
external int get _pageWidth;

/// Gives the page's phone frame the safe areas a real iPhone reports.
///
/// The app positions its top chips and capsules from MediaQuery.padding, which
/// is always zero in a browser. web/index.html draws the matching status bar
/// and home indicator over these two strips, and drops the frame at the same
/// page width as [_framedFrom].
class DemoBinding extends WidgetsFlutterBinding {
  static const _phoneInsets = EdgeInsets.only(top: 54, bottom: 26);
  static const _framedFrom = 861;

  static WidgetsBinding ensureInitialized() {
    DemoBinding();
    return WidgetsBinding.instance;
  }

  @override
  Widget wrapWithDefaultView(Widget rootWidget) => super.wrapWithDefaultView(
    Builder(
      builder: (context) {
        // Read first, so a resize across the breakpoint rebuilds this.
        final media = MediaQuery.of(context);
        final insets = _pageWidth >= _framedFrom
            ? _phoneInsets
            : EdgeInsets.zero;
        return MediaQuery(
          data: media.copyWith(padding: insets, viewPadding: insets),
          child: rootWidget,
        );
      },
    ),
  );
}
