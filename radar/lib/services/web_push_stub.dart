/// Fora do navegador não existe Web Push: o app usa as notificações locais.
abstract final class WebPush {
  static bool get supported => false;
  static bool get permitted => false;
  static Future<bool> requestPermission() async => false;
  static Future<String?> subscribe(String publicKey) async => null;
  static Future<String?> unsubscribe() async => null;
  static Map<String, String> takeLaunch() => const {};
  static void listen(void Function(Map<String, String> target) onOpen) {}
}
