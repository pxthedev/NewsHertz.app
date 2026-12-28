import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../routes.dart';
import '../theme/tokens.dart';
import 'primitives.dart';

/// Convite, na matéria, para o debate dela na Comunidade, com quantas pessoas
/// já publicaram. Sem resposta do servidor, o cartão não aparece.
class ArticleDebateCard extends StatefulWidget {
  const ArticleDebateCard({super.key, required this.article});
  final Article article;

  @override
  State<ArticleDebateCard> createState() => _ArticleDebateCardState();
}

class _ArticleDebateCardState extends State<ArticleDebateCard> {
  int? _total;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final debate = await Repo.instance.articleDebate(widget.article.id);
      if (mounted) setState(() => _total = debate.total);
    } on RepoException {
      // Extra da matéria: sem ele, a leitura segue igual.
    }
  }

  Future<void> _open() async {
    await Routes.openDebate(CommunityArticle.of(widget.article));
    if (mounted) await _load(); // a pessoa pode ter publicado
  }

  @override
  Widget build(BuildContext context) {
    final total = _total;
    if (total == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: RSpace.l),
      child: MergeSemantics(
        child: Pressable(
          pressedScale: 0.98,
          onTap: _open,
          child: RCard(
            child: Row(
              children: [
                const Icon(Icons.forum_outlined,
                    size: 24, color: RColors.radar),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(context.tr('Debater na Comunidade'),
                          style: RText.headline),
                      const SizedBox(height: 2),
                      Text(
                          context.tr(
                              switch (total) {
                                0 => 'Seja a primeira pessoa a publicar',
                                1 => '1 publicação sobre esta matéria',
                                _ => '{n} publicações sobre esta matéria',
                              },
                              {'n': total}),
                          style:
                              RText.footnote.withColor(RColors.textSecondary)),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                const Icon(Icons.chevron_right, color: RColors.textTertiary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
