import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../l10n/app_copy.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/community.dart';
import '../widgets/primitives.dart';
import '../widgets/system.dart' show showRSheet;

/// O que a Comunidade está falando de uma matéria.
class ArticleDebateScreen extends StatefulWidget {
  const ArticleDebateScreen({super.key, required this.article});
  final CommunityArticle article;

  @override
  State<ArticleDebateScreen> createState() => _ArticleDebateScreenState();
}

class _ArticleDebateScreenState extends State<ArticleDebateScreen> {
  late final AppState _state = AppScope.read(context);
  late final _posts = CommunityPosts((cursor) async {
    final page =
        await _state.repo.articleDebate(widget.article.id, before: cursor);
    return (items: page.items, nextCursor: page.nextCursor);
  });

  @override
  void initState() {
    super.initState();
    _posts.refresh();
  }

  @override
  void dispose() {
    _posts.dispose();
    super.dispose();
  }

  Future<void> _compose() async {
    final post = await showRSheet<CommunityPost>(context,
        builder: (_) => CommunityComposeSheet(article: widget.article));
    if (post != null && mounted) _posts.insert(post);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 4, 20, 12),
                    child: Row(
                      children: [
                        CircleButton(
                            icon: Icons.chevron_left,
                            label: context.tr('Voltar'),
                            onTap: () => Navigator.of(context).pop()),
                        const SizedBox(width: RSpace.s),
                        Expanded(
                          child: Semantics(
                              header: true,
                              child: Text(context.tr('Debate da matéria'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: RText.title2)),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: RefreshIndicator(
                      color: RColors.radar,
                      backgroundColor: RColors.bgElevated,
                      onRefresh: _posts.refresh,
                      child: CustomScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          SliverPadding(
                            padding: RSize.screenPadding,
                            sliver: SliverToBoxAdapter(
                              child: CommunityArticleCard(widget.article),
                            ),
                          ),
                          SliverPadding(
                            padding: RSize.screenPadding,
                            sliver: CommunityPostsSliver(
                              posts: _posts,
                              showArticle: false,
                              empty: const EmptyState(
                                  icon: Icons.forum_outlined,
                                  title: 'Seja a primeira pessoa a publicar',
                                  message:
                                      'Diga o que achou ou faça uma pergunta sobre a notícia.'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: RButton('Publicar sobre a matéria',
                        icon: Icons.edit_outlined, onPressed: _compose),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
