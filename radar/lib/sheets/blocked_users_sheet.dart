import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoActivityIndicator;
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/primitives.dart';
import '../widgets/system.dart';

Future<void> showBlockedUsersSheet(BuildContext context) =>
    showRSheet<void>(context, builder: (_) => const BlockedUsersSheet());

/// Lista de quem o leitor bloqueou nos comentários, com opção de desbloquear.
class BlockedUsersSheet extends StatefulWidget {
  const BlockedUsersSheet({super.key});
  @override
  State<BlockedUsersSheet> createState() => _BlockedUsersSheetState();
}

class _BlockedUsersSheetState extends State<BlockedUsersSheet> {
  List<BlockedUser>? _users;
  String? _error;
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final users = await AppScope.read(context).repo.blockedUsers();
      if (mounted) setState(() => _users = users);
    } on RepoException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _unblock(BlockedUser user) async {
    setState(() => _busy.add(user.id));
    try {
      await AppScope.read(context).repo.unblockUser(user.id);
      if (mounted) setState(() => _users?.remove(user));
    } on RepoException catch (e) {
      if (mounted) AppScope.read(context).showToast(e.message);
    } finally {
      if (mounted) setState(() => _busy.remove(user.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final users = _users;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(context.tr('Usuários bloqueados'), style: RText.title2),
        ),
        const SizedBox(height: RSpace.m),
        if (_error != null)
          Text(context.tr(_error!),
              style: RText.body.withColor(RColors.urgent))
        else if (users == null)
          const Padding(
            padding: EdgeInsets.all(RSpace.xl),
            child: Center(child: CupertinoActivityIndicator()),
          )
        else if (users.isEmpty)
          Text(context.tr('Você não bloqueou ninguém.'),
              style: RText.body.withColor(RColors.textSecondary))
        else
          for (final user in users)
            SizedBox(
              height: RSize.button,
              child: Row(children: [
                Expanded(
                  child: Text(
                      user.name.isEmpty ? context.tr('Leitor') : user.name,
                      overflow: TextOverflow.ellipsis,
                      style: RText.body),
                ),
                TextButton(
                  onPressed:
                      _busy.contains(user.id) ? null : () => _unblock(user),
                  child: Text(context.tr('Desbloquear')),
                ),
              ]),
            ),
        const SizedBox(height: RSpace.s),
        RButton('Fechar',
            kind: RButtonKind.text,
            onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}
