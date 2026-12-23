{{flutter_js}}
{{flutter_build_config}}

// CanvasKit servido junto com o app (e não pelo CDN do Google): abre sem
// internet e sem depender de outro servidor. O service worker é o sw.js.
_flutter.loader.load({ config: { canvasKitBaseUrl: 'canvaskit/' } });
