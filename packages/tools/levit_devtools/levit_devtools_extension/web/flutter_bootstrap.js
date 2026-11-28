{{flutter_js}}
{{flutter_build_config}}

// DevTools serves the renderer alongside this extension, including offline.
_flutter.loader.load({
  config: {canvasKitBaseUrl: new URL('canvaskit/', document.baseURI).href},
});
