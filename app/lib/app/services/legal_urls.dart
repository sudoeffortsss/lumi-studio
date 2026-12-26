/// Public legal document URLs (GitHub Pages). Source text lives in
/// `assets/legal/*.txt` (not bundled in the app).
abstract final class LegalUrls {
  static const String base =
      'https://sudoeffortsss.github.io/lumistudio-legal';

  static Uri terms(String localeCode) => Uri.parse(
        localeCode == 'es' ? '$base/terms-es.html' : '$base/terms.html',
      );

  static Uri privacy(String localeCode) => Uri.parse(
        localeCode == 'es'
            ? '$base/privacy-es.html'
            : '$base/privacy.html',
      );
}
