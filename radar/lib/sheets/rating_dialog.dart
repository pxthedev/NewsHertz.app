import 'package:material_ui/material_ui.dart';

import '../services/platform_services.dart';
import '../state/app_state.dart';

/// 20 · Pedido de avaliação. Usa só o pedido nativo da Apple
/// (SKStoreReviewController, via in_app_review): a App Store não aceita tela
/// própria de estrelas antes dele (regras 5.6.1 e 3.2.2(x)). O sistema decide
/// se mostra e limita a 3 vezes por ano; aqui pedimos no máximo uma vez,
/// depois de um momento positivo (terminar a 3ª matéria).
Future<void> showRatingDialog(BuildContext context) async {
  AppScope.read(context).markRatingAsked();
  await PlatformServices.instance.requestReview();
}
