import 'package:material_ui/material_ui.dart';

import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/primitives.dart';
import '../widgets/system.dart';

/// Confirma e cancela a renovação do NewsHertz Pro.
Future<void> showCancelProSheet(BuildContext context) =>
    showRSheet<void>(context, builder: (_) => const CancelProSheet());

class CancelProSheet extends StatefulWidget {
  const CancelProSheet({super.key});
  @override
  State<CancelProSheet> createState() => _CancelProSheetState();
}

class _CancelProSheetState extends State<CancelProSheet> {
  bool _busy = false;
  String? _error;

  Future<void> _cancel() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final state = AppScope.read(context);
    final done = context.tr('Assinatura do Pro cancelada.');
    try {
      await state.cancelPro();
      state.showToast(done);
      if (mounted) Navigator.of(context).pop();
    } on RepoException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on Object {
      if (mounted) {
        setState(
            () => _error = 'Não foi possível cancelar agora. Tente novamente.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final until = state.isPro ? state.proExpiresAt : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(context.tr('Cancelar o NewsHertz Pro?'),
              style: RText.title2),
        ),
        const SizedBox(height: 10),
        Text(
          until == null
              ? context.tr('Não haverá novas cobranças.')
              : context.tr(
                  'Não haverá novas cobranças. Seu Pro continua até {date} e depois a conta volta ao plano grátis.',
                  {
                      'date': MaterialLocalizations.of(context)
                          .formatShortDate(until)
                    }),
          style: RText.body.withColor(RColors.textSecondary),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(context.tr(_error!),
                style: RText.footnote.withColor(RColors.urgent)),
          ),
        ],
        const SizedBox(height: 20),
        RButton(_busy ? 'Cancelando…' : 'Cancelar assinatura',
            onPressed: _busy ? null : _cancel),
        const SizedBox(height: 4),
        RButton('Manter assinatura',
            kind: RButtonKind.text,
            onPressed: _busy ? null : () => Navigator.of(context).pop()),
      ],
    );
  }
}
