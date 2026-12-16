import 'package:material_ui/material_ui.dart';

import '../l10n/app_copy.dart';
import '../services/app_updates.dart';
import '../theme/tokens.dart';
import 'bip.dart';
import 'primitives.dart';

/// Aviso de versão nova no topo do app, com o Bip. Some sozinho quando não há
/// atualização.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, required this.updater});
  final AppUpdater updater;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final visible =
            updater.stage != UpdateStage.idle && updater.update != null;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween(begin: const Offset(0, -0.4), end: Offset.zero)
                  .animate(animation),
              child: child,
            ),
          ),
          child: visible
              ? _Card(key: const ValueKey('update'), updater: updater)
              : const SizedBox.shrink(),
        );
      },
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({super.key, required this.updater});
  final AppUpdater updater;

  @override
  Widget build(BuildContext context) {
    final update = updater.update!;
    final stage = updater.stage;
    final busy =
        stage == UpdateStage.downloading || stage == UpdateStage.installing;
    final String title;
    final String message;
    switch (stage) {
      case UpdateStage.downloading:
        title = 'Baixando a versão {version}…';
        message = '{percent}%';
      case UpdateStage.installing:
        title = 'Abrindo a versão {version}…';
        message = 'Só um instante.';
      case UpdateStage.failed:
        title = 'Versão {version} disponível';
        message = updater.error ?? '';
      default:
        title = 'Versão {version} disponível';
        message = updater.error ?? 'Tem novidade no NewsHertz. Atualiza aí!';
    }
    final values = {
      'version': update.version,
      'percent': (updater.progress * 100).round(),
    };

    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
        decoration: BoxDecoration(
          color: RColors.bgElevated,
          borderRadius: BorderRadius.circular(RRadius.card),
          border: Border.all(color: RColors.separator, width: 0.5),
          boxShadow: const [
            BoxShadow(
                color: Color(0x80000000), blurRadius: 24, offset: Offset(0, 8)),
          ],
        ),
        child: Row(
          children: [
            const BipGlyph(size: 30),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(context.tr(title, values), style: RText.subheadlineEmph),
                  const SizedBox(height: 2),
                  Text(context.tr(message, values),
                      style: RText.footnote.withColor(RColors.textSecondary)),
                  if (stage == UpdateStage.downloading) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(RRadius.pill),
                      child: LinearProgressIndicator(
                        value: updater.progress,
                        minHeight: 4,
                        color: RColors.radar,
                        backgroundColor: RColors.bgControl,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (!busy) ...[
              const SizedBox(width: 8),
              RButton('Atualizar',
                  onPressed: updater.apply, expand: false, height: 36),
              IconButton(
                tooltip: context.tr('Agora não'),
                onPressed: updater.later,
                icon: const Icon(Icons.close,
                    size: 20, color: RColors.textSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
