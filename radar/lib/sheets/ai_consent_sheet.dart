import 'package:material_ui/material_ui.dart';

import '../l10n/app_copy.dart';
import '../services/legal_links.dart';
import '../services/platform_services.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/primitives.dart';
import '../widgets/system.dart';

/// Pede permissão antes do primeiro uso dos recursos de IA (App Store, regra
/// 5.1.2(i)). Devolve true se o leitor já permitiu ou permitir agora.
/// A escolha fica guardada e pode ser mudada em Perfil > Recursos de IA.
Future<bool> ensureAiConsent(BuildContext context) async {
  final state = AppScope.read(context);
  if (state.aiConsent) return true;
  final allowed = await showRSheet<bool>(
    context,
    builder: (_) => const AiConsentSheet(),
  );
  if (allowed == null) return false; // fechou sem escolher: pergunta de novo depois
  state.setAiConsent(allowed);
  return allowed;
}

class AiConsentSheet extends StatelessWidget {
  const AiConsentSheet({super.key});

  @override
  Widget build(BuildContext context) {
    const points = [
      (
        Icons.graphic_eq,
        'O bate-papo com o Bip, os roteiros de vídeo, a narração em áudio e a tradução das matérias são feitos pelo Google Gemini, um serviço de inteligência artificial.'
      ),
      (
        Icons.article_outlined,
        'Enviamos só o texto público das matérias e o que você escreve para o Bip. Seu nome, email e histórico nunca são enviados.'
      ),
      (
        Icons.toggle_on_outlined,
        'Você pode desligar quando quiser em Perfil > Recursos de IA.'
      ),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Center(
            child: Icon(Icons.auto_awesome, size: 40, color: RColors.radar)),
        const SizedBox(height: 12),
        Semantics(
          header: true,
          child: Text(context.tr('Usar recursos de IA?'),
              textAlign: TextAlign.center, style: RText.title2),
        ),
        const SizedBox(height: 16),
        for (final p in points)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(p.$1, size: 20, color: RColors.radar),
                const SizedBox(width: 10),
                Expanded(
                    child: Text(context.tr(p.$2), style: RText.subheadline)),
              ],
            ),
          ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () =>
                PlatformServices.instance.openUrl(LegalLinks.privacy),
            child: Text(context.tr('Ver Política de Privacidade')),
          ),
        ),
        const SizedBox(height: 8),
        RButton('Permitir', onPressed: () => Navigator.of(context).pop(true)),
        const SizedBox(height: 4),
        RButton('Agora não',
            kind: RButtonKind.text,
            onPressed: () => Navigator.of(context).pop(false)),
      ],
    );
  }
}
