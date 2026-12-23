import 'package:material_ui/material_ui.dart';

import '../data/api/http_repository.dart';
import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../routes.dart';
import '../services/supabase_bridge.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import 'primitives.dart';
import 'system.dart';

/// Exclusão de conta dentro do app (App Store, regra 5.1.1(v)).
/// Pede confirmação, apaga a conta no servidor e volta para o login.
class DeleteAccountButton extends StatefulWidget {
  const DeleteAccountButton({super.key});
  @override
  State<DeleteAccountButton> createState() => _DeleteAccountButtonState();
}

class _DeleteAccountButtonState extends State<DeleteAccountButton> {
  bool _busy = false;

  Future<void> _confirmAndDelete() async {
    if (_busy) return;
    final confirmed = await showRSheet<bool>(
      context,
      builder: (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(sheet.tr('Excluir sua conta?'), style: RText.title2),
          ),
          const SizedBox(height: 10),
          Text(
            sheet.tr(
                'Isso apaga para sempre seu perfil, tópicos, matérias salvas, histórico de leitura, alertas, comentários e publicações. Não dá para desfazer.'),
            style: RText.body.withColor(RColors.textSecondary),
          ),
          if (AppScope.of(sheet).proRenews) ...[
            const SizedBox(height: 10),
            Text(
              sheet.tr(
                  'A assinatura do Pro também é cancelada, e você perde o Pro na hora.'),
              style: RText.body.withColor(RColors.textSecondary),
            ),
          ],
          const SizedBox(height: 20),
          _DangerButton(
            label: sheet.tr('Excluir conta permanentemente'),
            onTap: () => Navigator.of(sheet).pop(true),
          ),
          const SizedBox(height: 4),
          RButton('Cancelar',
              kind: RButtonKind.text,
              onPressed: () => Navigator.of(sheet).pop(false)),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final state = AppScope.read(context);
    final repo = state.repo;
    if (repo is! HttpRepository) return;
    setState(() => _busy = true);
    try {
      await repo.api.deleteAccount();
      try {
        await SupabaseBridge.signOut();
      } on Object {
        // A conta já foi apagada no servidor; o provedor social não retém nada local.
      }
      await state.reloadIdentity(refresh: false);
      state.showToast('Sua conta foi excluída.');
      if (!mounted) return;
      Navigator.of(context)
          .pushNamedAndRemoveUntil(Routes.account, (_) => false);
    } on RepoException catch (e) {
      state.showToast(e.message);
    } on Object {
      state.showToast('Não foi possível excluir a conta. Tente novamente.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _DangerButton(
        label: context.tr(_busy ? 'Excluindo…' : 'Excluir conta'),
        icon: Icons.delete_outline,
        outlined: true,
        onTap: _busy ? null : _confirmAndDelete,
      );
}

class _DangerButton extends StatelessWidget {
  const _DangerButton(
      {required this.label, this.onTap, this.icon, this.outlined = false});
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: Pressable(
        onTap: onTap,
        child: Container(
          height: RSize.button,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: outlined ? Colors.transparent : RColors.urgent,
            border: Border.all(color: RColors.urgent, width: 1.5),
            borderRadius: BorderRadius.circular(RRadius.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 20, color: RColors.urgent),
                const SizedBox(width: 8),
              ],
              Text(label,
                  style: RText.headline
                      .withColor(outlined ? RColors.urgent : Colors.white)),
            ],
          ),
        ),
      ),
    );
  }
}
