import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import 'legal_links.dart';
import 'platform_services.dart';

/// Abre a assinatura do Pro no site e passa a conferir quando ele é liberado.
void openProCheckout(BuildContext context) {
  final state = AppScope.read(context)..waitForPro();
  PlatformServices.instance.openUrl(ProLinks.checkout(state.userId));
}
