{{flutter_js}}
{{flutter_build_config}}

// Bootstrap 100% Offline-First:
// - Usa CanvasKit local (build/web/canvaskit/) sin depender de gstatic.com ni de internet.
// - No registra flutter_service_worker.js (deprecado) para evitar caches atascadas en Brave.
_flutter.loader.load({
  config: {
    canvasKitBaseUrl: 'canvaskit/',
  },
});
