import 'package:material_ui/material_ui.dart';

import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import 'primitives.dart';

/// Botão "Li esta notícia". Só a leitura confirmada conta para a sequência de
/// dias e para os furos do leitor.
class ConfirmReadButton extends StatefulWidget {
  const ConfirmReadButton(
      {super.key, required this.articleId, this.kind = RButtonKind.primary});
  final String articleId;

  /// Secundário quando outra ação da tela já é a principal.
  final RButtonKind kind;

  @override
  State<ConfirmReadButton> createState() => _ConfirmReadButtonState();
}

class _ConfirmReadButtonState extends State<ConfirmReadButton> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        AppScope.read(context).refreshReadStatus(widget.articleId);
      }
    });
  }

  Future<void> _confirm() async {
    final state = AppScope.read(context);
    setState(() => _busy = true);
    try {
      final result = await state.confirmRead(widget.articleId);
      if (!mounted) return;
      final streak = state.week.streakDays;
      state.showToast(result.alreadyRead
          ? context.tr('Você já tinha confirmado esta leitura.')
          : result.scoop
              ? context.tr('Leitura confirmada · +1 furo · {n} dias seguidos',
                  {'n': streak})
              : context
                  .tr('Leitura confirmada · {n} dias seguidos', {'n': streak}));
    } on RepoException catch (e) {
      if (mounted) state.showToast(context.tr(e.message));
    } on Exception {
      if (mounted) {
        state.showToast(context.tr('Não foi possível confirmar a leitura.'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.isReadConfirmed(widget.articleId)) {
      return Semantics(
        label: context.tr('Leitura confirmada'),
        child: ExcludeSemantics(
          child: Container(
            constraints: const BoxConstraints(minHeight: RSize.button),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: RColors.tint(RColors.radar),
              borderRadius: BorderRadius.circular(RRadius.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.check_circle, size: 20, color: RColors.radar),
                const SizedBox(width: 8),
                Text(context.tr('Leitura confirmada'),
                    style: RText.headline.withColor(RColors.radar)),
              ],
            ),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RButton(
          _busy ? 'Confirmando…' : 'Li esta notícia',
          icon: Icons.check_circle_outline,
          kind: widget.kind,
          onPressed: _busy ? null : _confirm,
        ),
        const SizedBox(height: 6),
        Text(
          context.tr(
              'Confirme quando terminar de ler: conta para sua sequência e seus furos.'),
          textAlign: TextAlign.center,
          style: RText.caption1.withColor(RColors.textTertiary),
        ),
      ],
    );
  }
}
