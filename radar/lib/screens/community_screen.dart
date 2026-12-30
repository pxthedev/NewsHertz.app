import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../l10n/app_copy.dart';
import '../routes.dart';
import '../services/analytics.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/community.dart';
import '../widgets/conversation.dart';
import '../widgets/primitives.dart';
import '../widgets/system.dart' show showRSheet;

/// Comunidade: publicações de todo mundo ou só de quem a pessoa segue.
class CommunityScreen extends StatefulWidget {
  const CommunityScreen({super.key, this.tab = false, this.share});

  /// Aba da barra: sem botão de voltar e com espaço para a barra flutuante.
  final bool tab;

  /// Matéria compartilhada como post: a nova publicação já abre com ela.
  final CommunityArticle? share;

  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen> {
  late final AppState _state = AppScope.read(context);
  late final _all =
      CommunityPosts((cursor) => _state.repo.communityFeed(before: cursor));
  late final _following = CommunityPosts(
      (cursor) => _state.repo.communityFeed(following: true, before: cursor));
  int _tab = 0;

  CommunityPosts get _posts => _tab == 0 ? _all : _following;

  @override
  void initState() {
    super.initState();
    _state.openedCommunity();
    _all.refresh();
    if (widget.share case final article?) {
      // Depois da transição, para a folha não subir junto com a tela.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final entrance = mounted ? ModalRoute.of(context)?.animation : null;
        if (entrance == null || entrance.isCompleted) {
          if (mounted) _compose(article);
          return;
        }
        void entered(AnimationStatus status) {
          if (status.isAnimating) return;
          entrance.removeStatusListener(entered);
          if (mounted && status.isCompleted) _compose(article);
        }

        entrance.addStatusListener(entered);
      });
    }
  }

  @override
  void dispose() {
    _all.dispose();
    _following.dispose();
    super.dispose();
  }

  void _select(int tab) {
    setState(() => _tab = tab);
    // Quem a pessoa segue pode ter mudado desde a última vez.
    if (tab == 1 || !_all.loaded) _posts.refresh();
  }

  void _searchPeople() => Routes.push(Routes.communitySearch);

  Future<void> _compose([CommunityArticle? article]) async {
    final post = await showRSheet<CommunityPost>(context,
        builder: (_) => CommunityComposeSheet(article: article));
    if (post == null || !mounted) return;
    if (article != null) {
      Analytics.log('article_shared', {'id': article.id, 'channel': 'post'});
    }
    _all.insert(post);
    if (_following.loaded) _following.insert(post);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Scaffold(
      floatingActionButton: Padding(
        padding: EdgeInsets.only(bottom: widget.tab ? RSize.tabBar + 4 : 0),
        child: Pressable(
          onTap: _compose,
          pressedScale: 0.92,
          haptic: true,
          semanticLabel: context.tr('Nova publicação'),
          child: Container(
            width: 58,
            height: 58,
            decoration: const BoxDecoration(
              color: RColors.radar,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                    color: Color(0x80000000),
                    blurRadius: 18,
                    offset: Offset(0, 6)),
              ],
            ),
            child: const Icon(Icons.edit_outlined,
                size: 24, color: RColors.onRadar),
          ),
        ),
      ),
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                      widget.tab ? 20 : 18, widget.tab ? 8 : 4, 20, 12),
                  child: Row(
                    children: [
                      if (!widget.tab) ...[
                        CircleButton(
                            icon: Icons.chevron_left,
                            label: context.tr('Voltar'),
                            onTap: () => Navigator.of(context).pop()),
                        const SizedBox(width: RSpace.s),
                      ],
                      Expanded(
                        child: Semantics(
                            header: true,
                            child: Text(context.tr('Comunidade'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: widget.tab
                                    ? RText.largeTitle
                                    : RText.title2)),
                      ),
                      CircleButton(
                          icon: Icons.search,
                          label: context.tr('Pesquisar pessoas'),
                          onTap: _searchPeople),
                      const SizedBox(width: RSpace.m),
                      if (state.userId case final id?)
                        Pressable(
                          onTap: () => Routes.openPerson(id),
                          semanticLabel: context.tr('Meu perfil'),
                          child: PersonAvatar(
                              name: state.userName,
                              size: 36,
                              photo: state.userAvatar,
                              color: state.userAccent.color),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: RSize.screenPadding,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: SegmentedPill(
                        segments: const ['Pra você', 'Seguindo'],
                        index: _tab,
                        onChanged: _select),
                  ),
                ),
                const SizedBox(height: RSpace.xs),
                Expanded(
                  child: RefreshIndicator(
                    color: RColors.radar,
                    backgroundColor: RColors.bgElevated,
                    onRefresh: _posts.refresh,
                    child: CustomScrollView(
                      key: ValueKey(_tab),
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                              20,
                              0,
                              20,
                              MediaQuery.paddingOf(context).bottom +
                                  (widget.tab ? RSize.tabBar + 100 : 90)),
                          sliver: CommunityPostsSliver(
                            posts: _posts,
                            empty: _tab == 0
                                ? EmptyState(
                                    icon: Icons.forum_outlined,
                                    title: 'Seja a primeira pessoa a publicar',
                                    message:
                                        'Conte uma novidade, dê sua opinião ou faça uma pergunta.',
                                    actionLabel: 'Publicar',
                                    onAction: _compose)
                                : EmptyState(
                                    icon: Icons.group_outlined,
                                    title: 'Nada por aqui ainda',
                                    message:
                                        'Siga pessoas para ver as publicações delas aqui.',
                                    actionLabel: 'Pesquisar pessoas',
                                    onAction: _searchPeople),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
