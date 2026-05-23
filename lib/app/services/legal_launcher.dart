import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../state/locale_notifier.dart';
import 'legal_urls.dart';

enum LegalDocument { terms, privacy }

/// Opens Terms or Privacy on GitHub Pages in an in-app browser (same
/// pattern as Sephora product links on Home / Full Look).
abstract final class LegalLauncher {
  static bool _opening = false;

  static Future<void> open(
    BuildContext context, {
    required LegalDocument document,
  }) async {
    if (_opening) return;
    _opening = true;
    try {
      final locale = LocaleScope.of(context).localeCode;
      final uri = switch (document) {
        LegalDocument.terms => LegalUrls.terms(locale),
        LegalDocument.privacy => LegalUrls.privacy(locale),
      };
      await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
    } finally {
      _opening = false;
    }
  }
}
