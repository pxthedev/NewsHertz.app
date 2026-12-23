import 'package:material_ui/material_ui.dart';

import '../l10n/app_copy.dart';
import '../theme/tokens.dart';
import 'primitives.dart';

// Peças comuns aos comentários das matérias e à Comunidade: ações, erro e as
// folhas de excluir, denunciar e bloquear (App Store, regra 1.2).

/// Coração + contagem. Curtido fica rosa e dá um pulinho.
class LikeAction extends StatelessWidget {
  const LikeAction(
      {super.key,
      required this.liked,
      required this.count,
      required this.onTap});

  final bool liked;
  final int count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = liked ? RColors.pink : RColors.textSecondary;
    final action = context.tr(liked ? 'Descurtir' : 'Curtir');
    return Pressable(
      onTap: onTap,
      pressedScale: 0.9,
      haptic: true,
      selected: liked,
      semanticLabel: '$action · $count',
      child: ExcludeSemantics(
        child: SizedBox(
          height: RSize.minTap,
          child: Padding(
            padding: const EdgeInsets.only(right: RSpace.l),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  switchInCurve: Curves.easeOutBack,
                  transitionBuilder: (child, anim) =>
                      ScaleTransition(scale: anim, child: child),
                  child: Icon(
                    liked
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    key: ValueKey(liked),
                    size: 18,
                    color: color,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  count > 0 ? '$count' : action,
                  style: RText.footnoteEmph.withColor(color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TextAction extends StatelessWidget {
  const TextAction(
      {super.key, required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      pressedScale: 0.94,
      semanticLabel: context.tr(label),
      child: ExcludeSemantics(
        child: SizedBox(
          height: RSize.minTap,
          child: Padding(
            padding: const EdgeInsets.only(right: RSpace.l),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 17, color: RColors.textSecondary),
                const SizedBox(width: 5),
                Text(context.tr(label),
                    style: RText.footnoteEmph.withColor(RColors.textSecondary)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ErrorLine extends StatelessWidget {
  const ErrorLine({super.key, required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded,
              size: 18, color: RColors.orange),
          const SizedBox(width: RSpace.s),
          Expanded(
            child: Text(context.tr(message),
                style: RText.footnote.withColor(RColors.textSecondary)),
          ),
          if (onRetry != null)
            Pressable(
              onTap: onRetry,
              child: SizedBox(
                height: RSize.minTap,
                child: Center(
                  child: Text(context.tr('Tentar de novo'),
                      style: RText.footnoteEmph.withColor(RColors.radar)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Confirmação de exclusão no padrão de sheet do app.
class DeleteSheet extends StatelessWidget {
  const DeleteSheet(
      {super.key,
      required this.title,
      required this.body,
      this.withReplies = false});

  final String title;
  final String body;
  final bool withReplies;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const IconTile(
            icon: Icons.delete_outline_rounded,
            color: RColors.urgent,
            size: 52),
        const SizedBox(height: RSpace.l),
        Semantics(
          header: true,
          child: Text(context.tr(title),
              style: RText.title3, textAlign: TextAlign.center),
        ),
        const SizedBox(height: RSpace.s),
        Text(
          body,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: RText.subheadline.withColor(RColors.textSecondary),
        ),
        if (withReplies) ...[
          const SizedBox(height: RSpace.s),
          Text(context.tr('As respostas também serão excluídas.'),
              textAlign: TextAlign.center,
              style: RText.footnoteEmph.withColor(RColors.orange)),
        ],
        const SizedBox(height: RSpace.xl),
        Pressable(
          onTap: () => Navigator.of(context).pop(true),
          haptic: true,
          child: Container(
            height: RSize.button,
            width: double.infinity,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: RColors.tint(RColors.urgent, 0.18),
              borderRadius: BorderRadius.circular(RRadius.pill),
            ),
            child: Text(context.tr('Excluir'),
                style: RText.headline.withColor(RColors.urgent)),
          ),
        ),
        const SizedBox(height: RSpace.s),
        RButton('Cancelar',
            kind: RButtonKind.text,
            onPressed: () => Navigator.of(context).pop(false)),
      ],
    );
  }
}

enum ModerationAction { report, block }

/// Opções para o que outra pessoa escreveu. [report] nulo: só bloquear.
class ModerationSheet extends StatelessWidget {
  const ModerationSheet(
      {super.key,
      required this.name,
      this.report = 'Denunciar comentário',
      this.blockNote =
          'Ao bloquear, você deixa de ver os comentários dessa pessoa. Dá para desbloquear em Perfil > Usuários bloqueados.'});
  final String name;
  final String? report;
  final String blockNote;

  @override
  Widget build(BuildContext context) {
    Widget option(ModerationAction value, IconData icon, String label, Color color) =>
        Pressable(
          onTap: () => Navigator.of(context).pop(value),
          child: SizedBox(
            height: RSize.button,
            child: Row(children: [
              Icon(icon, color: color),
              const SizedBox(width: RSpace.m),
              Expanded(
                  child: Text(label, style: RText.headline.withColor(color))),
            ]),
          ),
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (report case final report?) ...[
          option(ModerationAction.report, Icons.flag_outlined,
              context.tr(report), RColors.urgent),
          const HairlineDivider(),
        ],
        option(ModerationAction.block, Icons.block,
            context.tr('Bloquear {name}', {'name': name}), RColors.textPrimary),
        const SizedBox(height: RSpace.s),
        Text(context.tr(blockNote),
            style: RText.footnote.withColor(RColors.textTertiary)),
        const SizedBox(height: RSpace.s),
        RButton('Cancelar',
            kind: RButtonKind.text,
            onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}

/// Motivo da denúncia; o valor vai para o servidor.
class ReportSheet extends StatelessWidget {
  const ReportSheet({super.key});

  static const _reasons = [
    ('spam', 'Spam ou propaganda'),
    ('ofensivo', 'Conteúdo ofensivo ou discurso de ódio'),
    ('assedio', 'Assédio ou ameaça'),
    ('outro', 'Outro motivo'),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(context.tr('Por que você está denunciando?'),
              style: RText.title3),
        ),
        const SizedBox(height: RSpace.s),
        for (final (value, label) in _reasons)
          Pressable(
            onTap: () => Navigator.of(context).pop(value),
            child: SizedBox(
              height: RSize.button,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(context.tr(label), style: RText.body),
              ),
            ),
          ),
        RButton('Cancelar',
            kind: RButtonKind.text,
            onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}
