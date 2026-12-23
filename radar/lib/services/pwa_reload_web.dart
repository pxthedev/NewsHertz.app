import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Troca o PWA pela versão nova: atualiza o service worker, limpa o cache dele
/// e recarrega a página, que então baixa tudo de novo do servidor. O service
/// worker não é desregistrado: isso cancelaria as notificações.
Future<void> reloadToNewVersion() async {
  try {
    final registrations =
        await web.window.navigator.serviceWorker.getRegistrations().toDart;
    for (final registration in registrations.toDart) {
      await registration.update().toDart;
    }
  } on Object {
    // Sem service worker (ou bloqueado): o recarregamento já resolve.
  }
  try {
    final keys = await web.window.caches.keys().toDart;
    for (final key in keys.toDart) {
      await web.window.caches.delete(key.toDart).toDart;
    }
  } on Object {
    // Navegador sem Cache Storage.
  }
  web.window.location.reload();
}
