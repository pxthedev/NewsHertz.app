import '../data/models.dart';

/// Páginas públicas servidas pelo backend (App Store, regras 1.5 e 5.1.1(i)).
/// Os mesmos endereços vão nos campos do App Store Connect.
abstract final class LegalLinks {
  static const _host = Article.shareHost;
  static const privacy = 'https://$_host/privacidade';
  static const terms = 'https://$_host/termos';
  static const support = 'https://$_host/suporte';
}
