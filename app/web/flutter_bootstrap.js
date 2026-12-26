{{flutter_js}}
{{flutter_build_config}}

_flutter.loader.load({
  config: {
    // Render into the phone frame instead of the whole page.
    hostElement: document.querySelector('#app'),
    // Serve the fallback font from here, so the demo makes no outside requests.
    fontFallbackBaseUrl: 'fonts/',
  },
});
