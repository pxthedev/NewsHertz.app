import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Notificações do PWA (Web Push). O service worker é o `web/sw.js`.
///
/// No iPhone só existe com o app instalado na Tela de Início (iOS 16.4+);
/// numa aba do Safari [supported] é falso.
abstract final class WebPush {
  static bool get supported =>
      web.window.has('Notification') &&
      web.window.has('PushManager') &&
      web.window.navigator.has('serviceWorker');

  static bool get permitted =>
      supported && web.Notification.permission == 'granted';

  /// Precisa ser chamado direto do toque: o Safari recusa o pedido se houver
  /// uma espera (rede, por exemplo) antes dele.
  static Future<bool> requestPermission() async {
    if (!supported) return false;
    final result = await web.Notification.requestPermission().toDart;
    return result.toDart == 'granted';
  }

  static Future<web.ServiceWorkerRegistration> _ready() =>
      web.window.navigator.serviceWorker.ready.toDart
          .timeout(const Duration(seconds: 15));

  /// Inscrição deste aparelho em JSON (endpoint e chaves), como o backend guarda.
  static Future<String?> subscribe(String publicKey) async {
    if (!permitted) return null;
    final manager = (await _ready()).pushManager;
    final options = web.PushSubscriptionOptionsInit(
      userVisibleOnly: true,
      applicationServerKey: _decode(publicKey).toJS,
    );
    web.PushSubscription subscription;
    try {
      subscription = await manager.subscribe(options).toDart;
    } on Object {
      // Inscrição antiga feita com outra chave do servidor: refaz.
      final old = await manager.getSubscription().toDart;
      if (old == null) rethrow;
      await old.unsubscribe().toDart;
      subscription = await manager.subscribe(options).toDart;
    }
    return _encode(subscription);
  }

  /// Cancela a inscrição e devolve a que valia, para o backend esquecê-la.
  static Future<String?> unsubscribe() async {
    if (!supported) return null;
    final subscription =
        await (await _ready()).pushManager.getSubscription().toDart;
    if (subscription == null) return null;
    final token = _encode(subscription);
    await subscription.unsubscribe().toDart;
    return token;
  }

  static String _encode(web.PushSubscription s) {
    String key(String name) => base64Url
        .encode(s.getKey(name)!.toDart.asUint8List())
        .replaceAll('=', '');
    return jsonEncode(
        {'endpoint': s.endpoint, 'p256dh': key('p256dh'), 'auth': key('auth')});
  }

  static Uint8List _decode(String value) =>
      base64Url.decode(base64Url.normalize(value));

  /// Matéria da notificação que abriu o app (`?materia=`). Sai do endereço
  /// para um recarregamento não abrir a mesma matéria de novo.
  static String? takeLaunchArticle() {
    final uri = Uri.base;
    final id = uri.queryParameters['materia'];
    if (id == null) return null;
    web.window.history.replaceState(web.window.history.state, '', uri.path);
    return id;
  }

  /// Toque numa notificação com o app já aberto.
  static void listen(void Function(String articleId) onOpen) {
    if (!web.window.navigator.has('serviceWorker')) return;
    web.window.navigator.serviceWorker.addEventListener(
      'message',
      (web.MessageEvent event) {
        final data = event.data.dartify();
        if (data is! Map || data['type'] != 'open-article') return;
        final id = data['articleId'];
        if (id is String) onOpen(id);
      }.toJS,
    );
  }
}
