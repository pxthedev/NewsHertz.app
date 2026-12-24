import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoActivityIndicator;
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../routes.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/conversation.dart';
import '../widgets/primitives.dart';
import '../widgets/social.dart';

/// Pesquisa de pessoas da Comunidade, pelo nome ou pelo @.
class CommunitySearchScreen extends StatefulWidget {
  const CommunitySearchScreen({super.key});

  @override
  State<CommunitySearchScreen> createState() => _CommunitySearchScreenState();
}

class _CommunitySearchScreenState extends State<CommunitySearchScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  List<CommunityProfile> _people = const [];

  /// Texto a que [_people] responde; vazio enquanto não há resultado.
  String _resultFor = '';
  String? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  String get _query => _controller.text.trim();

  /// O servidor pesquisa a partir de duas letras, sem contar o "@".
  bool get _ready => _query.replaceFirst('@', '').trim().length >= 2;

  void _changed(String _) {
    _debounce?.cancel();
    setState(() {
      _error = null;
      if (!_ready) _resultFor = '';
    });
    if (_ready) _debounce = Timer(const Duration(milliseconds: 300), _run);
  }

  Future<void> _run() async {
    _debounce?.cancel();
    if (!_ready) return;
    final query = _query;
    if (_error != null) setState(() => _error = null);
    try {
      final people =
          await AppScope.read(context).repo.searchCommunityPeople(query);
      if (!mounted || query != _query) return;
      setState(() {
        _people = people;
        _resultFor = query;
      });
    } on RepoException catch (e) {
      if (mounted && query == _query) setState(() => _error = e.message);
    }
  }

  Future<void> _open(CommunityProfile person) async {
    FocusScope.of(context).unfocus();
    await Routes.openPerson(person.id);
    // Pode ter seguido ou bloqueado a pessoa no perfil.
    if (mounted) await _run();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 4, 20, 4),
                  child: Row(
                    children: [
                      CircleButton(
                          icon: Icons.chevron_left,
                          label: context.tr('Voltar'),
                          onTap: () => Navigator.of(context).pop()),
                      const SizedBox(width: RSpace.s),
                      Expanded(child: _field(context)),
                    ],
                  ),
                ),
                Expanded(child: _results(context)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(BuildContext context) => Container(
        height: 46,
        padding: const EdgeInsets.only(left: 12),
        decoration: BoxDecoration(
          color: RColors.bgCard,
          borderRadius: BorderRadius.circular(RRadius.field),
          border: Border.all(color: RColors.radar, width: 1.5),
        ),
        child: Row(
          children: [
            const Icon(Icons.search, color: RColors.textSecondary, size: 20),
            const SizedBox(width: RSpace.s),
            Expanded(
              child: TextField(
                controller: _controller,
                autofocus: true,
                autocorrect: false,
                cursorColor: RColors.radar,
                keyboardAppearance: Brightness.dark,
                style: RText.body,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration.collapsed(
                  hintText: context.tr('Nome ou @'),
                  hintStyle: RText.body.withColor(RColors.textTertiary),
                ),
                onChanged: _changed,
                onSubmitted: (_) => _run(),
              ),
            ),
            if (_controller.text.isNotEmpty)
              Pressable(
                onTap: () {
                  _controller.clear();
                  _changed('');
                },
                semanticLabel: context.tr('Limpar'),
                child: const SizedBox(
                  width: RSize.minTap,
                  height: RSize.minTap,
                  child: Icon(Icons.cancel,
                      size: 18, color: RColors.textTertiary),
                ),
              ),
          ],
        ),
      );

  Widget _results(BuildContext context) {
    Widget message(Widget child) => ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(20, RSpace.l, 20, 40),
        children: [child]);
    if (!_ready) {
      return message(const EmptyState(
          icon: Icons.person_search_outlined,
          title: 'Encontre pessoas',
          message: 'Digite o nome ou o @ de quem você procura.'));
    }
    if (_error case final error?) {
      return message(ErrorLine(message: error, onRetry: _run));
    }
    if (_resultFor.isEmpty) {
      return message(const Center(child: CupertinoActivityIndicator()));
    }
    // Enquanto a próxima resposta não chega, ficam os resultados anteriores.
    if (_people.isEmpty) {
      return message(const EmptyState(
          icon: Icons.person_search_outlined,
          title: 'Ninguém encontrado',
          message: 'Confira o nome ou o @ e tente de novo.'));
    }
    return ListView.builder(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(
          20, RSpace.s, 20, MediaQuery.paddingOf(context).bottom + 24),
      itemCount: _people.length,
      itemBuilder: (context, i) => CommunityPersonTile(
          person: _people[i], onTap: () => _open(_people[i])),
    );
  }
}

/// Uma pessoa no resultado: avatar, nome, @ e seguidores.
class CommunityPersonTile extends StatelessWidget {
  const CommunityPersonTile(
      {super.key, required this.person, required this.onTap});
  final CommunityProfile person;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final followers = '${person.followers} '
        '${context.tr(person.followers == 1 ? 'seguidor' : 'seguidores')}';
    final tag = person.mine
        ? 'Você'
        : person.followedByMe
            ? 'Seguindo'
            : null;
    return Pressable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: RSpace.s + 2),
        child: Row(
          children: [
            PersonAvatar(
                name: person.name,
                size: 44,
                photo: person.mine ? AppScope.of(context).userAvatar : null,
                color: person.accent == null
                    ? null
                    : ProfileAccent.fromKey(person.accent).color),
            const SizedBox(width: RSpace.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(person.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: RText.subheadlineEmph),
                      ),
                      if (person.verified) ...[
                        const SizedBox(width: RSpace.xs),
                        const VerifiedBadge(size: 14),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                      [
                        if (person.handle.isNotEmpty) '@${person.handle}',
                        if (person.followers > 0) followers,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RText.footnote.withColor(RColors.textSecondary)),
                ],
              ),
            ),
            if (tag != null) ...[
              const SizedBox(width: RSpace.s),
              Text(context.tr(tag),
                  style: RText.footnote.withColor(RColors.textTertiary)),
            ],
            const SizedBox(width: RSpace.xs),
            const Icon(Icons.chevron_right,
                size: 20, color: RColors.textTertiary),
          ],
        ),
      ),
    );
  }
}
