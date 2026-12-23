import '../l10n/app_copy.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart' show Icons, Scaffold;
import 'package:flutter_tabler_icons/flutter_tabler_icons.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../routes.dart';
import '../theme/tokens.dart';
import '../widgets/conversation.dart';
import '../widgets/primitives.dart';

/// 07 · Explorar: abre pela tela Agora.
///
/// Busca no topo, "Em alta agora" como lista editorial (número grande, sem
/// cartão por item), tópicos agrupados num cartão só, com o ícone Tabler de
/// cada categoria, e pessoas em círculo ([PersonAvatar]).
class ExploreScreen extends StatefulWidget {
  const ExploreScreen({super.key});

  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends State<ExploreScreen> {
  ExploreData? _data;
  String? _error;

  /// Respiro entre as seções da tela.
  static const _sectionGap = 28.0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final d = await Repo.instance.explore();
      if (mounted) setState(() => _data = d);
    } on RepoException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _openRanking(List<TrendingItem> trending) async {
    final articles = await Repo.instance.articles([for (final t in trending) t.articleId]);
    await Routes.openList('Em alta agora', articles);
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final data = _data;
    final padding = EdgeInsets.fromLTRB(RSpace.screen, top + RSpace.s, RSpace.screen, MediaQuery.paddingOf(context).bottom + 40);
    final header = [
      Row(
        children: [
          Transform.translate(
            offset: const Offset(-2, 0),
            child: CircleButton(
                icon: Icons.chevron_left,
                label: context.tr('Voltar'),
                onTap: () => Navigator.of(context).pop()),
          ),
          const SizedBox(width: RSpace.s),
          Expanded(
              child: Semantics(
                  header: true,
                  child: Text(context.tr('Explorar'), style: RText.title1))),
        ],
      ),
      const SizedBox(height: 14),
      const _SearchFieldButton(),
      const SizedBox(height: _sectionGap),
    ];
    if (data == null) {
      return _page(ListView(
        padding: padding,
        children: [
          ...header,
          if (_error != null)
            EmptyState(
              icon: TablerIcons.wifi_off,
              title: _error!,
              message: 'Confira a conexão e tente de novo.',
              actionLabel: 'Tentar de novo',
              onAction: _load,
            )
          else
            const Padding(padding: EdgeInsets.all(RSpace.xl), child: CupertinoActivityIndicator()),
        ],
      ));
    }
    final trending = data.trending;
    final topics = data.topics;
    return _page(ListView(
      padding: padding,
      children: [
        ...header,
        if (trending.isNotEmpty) ...[
          SectionHeader(
            'Em alta agora',
            action: 'Ver ranking',
            onAction: () => _openRanking(trending),
          ),
          for (var i = 0; i < trending.length; i++) ...[
            _TrendingRow(rank: i + 1, item: trending[i]),
            if (i < trending.length - 1) const HairlineDivider(indent: _TrendingRow.textInset),
          ],
          const SizedBox(height: _sectionGap),
        ],
        if (topics.isNotEmpty) ...[
          const SectionHeader('Tópicos'),
          const SizedBox(height: RSpace.s),
          RCard(
            padding: const EdgeInsets.symmetric(horizontal: RSpace.l),
            child: Column(
              children: [
                for (var i = 0; i < topics.length; i++) ...[
                  _TopicRow(stat: topics[i]),
                  if (i < topics.length - 1) const HairlineDivider(indent: _TopicRow.textInset),
                ],
              ],
            ),
          ),
          const SizedBox(height: _sectionGap),
        ],
        if (data.people.isNotEmpty) ...[
          const SectionHeader('Pessoas em destaque'),
          const SizedBox(height: RSpace.m),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final p in data.people)
                  Padding(
                    padding: const EdgeInsets.only(right: RSpace.m),
                    child: _PersonChip(person: p),
                  ),
              ],
            ),
          ),
        ],
      ],
    ));
  }

  Widget _page(Widget list) => Scaffold(
        body: Center(
          child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120), child: list),
        ),
      );
}

/// Campo de busca: abre a tela de busca. Mesma forma do RTextField
/// (fundo bg/card, raio de campo, sem borda).
class _SearchFieldButton extends StatelessWidget {
  const _SearchFieldButton();

  @override
  Widget build(BuildContext context) {
    return Pressable(
      pressedScale: 0.99,
      semanticLabel: context.tr('Buscar empresas, pessoas e tópicos'),
      onTap: Routes.openSearch,
      child: ExcludeSemantics(
        child: Container(
          height: RSize.minTap,
          padding: const EdgeInsets.symmetric(horizontal: RSpace.m),
          decoration: BoxDecoration(color: RColors.bgCard, borderRadius: BorderRadius.circular(RRadius.field)),
          child: Row(
            children: [
              const Icon(TablerIcons.search, color: RColors.textSecondary, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.tr('Empresas, pessoas e tópicos'),
                  style: RText.body.withColor(RColors.textSecondary),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Explorar dentro da tela Agora: os tópicos com o movimento do dia, em uma
/// fileira que desliza. "Ver tudo" abre a página completa.
class ExploreStrip extends StatefulWidget {
  const ExploreStrip({super.key, required this.refreshedAt});

  /// Muda a cada atualização da tela Agora; os números acompanham.
  final DateTime refreshedAt;

  @override
  State<ExploreStrip> createState() => _ExploreStripState();
}

class _ExploreStripState extends State<ExploreStrip> {
  List<TopicStat>? _topics;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ExploreStrip old) {
    super.didUpdateWidget(old);
    if (old.refreshedAt != widget.refreshedAt) _load();
  }

  Future<void> _load() async {
    try {
      final data = await Repo.instance.explore();
      if (mounted) setState(() => _topics = data.topics);
    } on RepoException {
      // Sem conexão ficam os últimos números; "Ver tudo" mostra o erro.
    }
  }

  @override
  Widget build(BuildContext context) {
    final topics = _topics ?? const <TopicStat>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader('Explorar',
            action: 'Ver tudo', onAction: () => Routes.push(Routes.explore)),
        if (topics.isNotEmpty) ...[
          const SizedBox(height: RSpace.xs),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(
              children: [
                for (final (i, t) in topics.indexed) ...[
                  if (i > 0) const SizedBox(width: 10),
                  _TopicTile(stat: t),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _TopicTile extends StatelessWidget {
  const _TopicTile({required this.stat});
  final TopicStat stat;

  @override
  Widget build(BuildContext context) {
    final c = stat.category;
    final today = context.tr('{n} hoje', {'n': stat.today});
    return Pressable(
      onTap: () => Routes.openTopic(c),
      semanticLabel: '${c.label}, $today, ${stat.delta}',
      child: ExcludeSemantics(
        child: SizedBox(
          width: 132,
          child: RCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(c.icon, size: 22, color: c.color),
                    const Spacer(),
                    _Delta(stat.delta),
                  ],
                ),
                const SizedBox(height: 14),
                Text(c.label,
                    style: RText.subheadlineEmph,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                Text(today,
                    style: RText.footnote.withColor(RColors.textSecondary)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Linha do ranking: número grande à esquerda (o 1º em limão), título e
/// quantas pessoas estão lendo. Sem cartão, separada por fio fino.
class _TrendingRow extends StatelessWidget {
  const _TrendingRow({required this.rank, required this.item});
  final int rank;
  final TrendingItem item;

  static const _rankWidth = 32.0;
  static const textInset = _rankWidth + RSpace.s;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Pressable(
        pressedScale: 0.99,
        onTap: () => Routes.openArticle(item.articleId, source: 'feed'),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: _rankWidth,
                child: Text(
                  '$rank',
                  style: RText.title2.copyWith(
                    color: rank == 1 ? RColors.radar : RColors.textTertiary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    height: 1.0,
                  ),
                ),
              ),
              const SizedBox(width: RSpace.s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.title, style: RText.subheadlineEmph, maxLines: 2, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: RSpace.xs),
                    Row(
                      children: [
                        const Icon(TablerIcons.eye, color: RColors.textSecondary, size: 13),
                        const SizedBox(width: RSpace.xs),
                        Flexible(
                          child: Text(
                            item.readers,
                            style: RText.caption1.withColor(RColors.textSecondary),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Linha de tópico dentro do cartão agrupado: ícone da categoria, nome,
/// quantas notícias hoje e a variação (limão quando sobe).
class _TopicRow extends StatelessWidget {
  const _TopicRow({required this.stat});
  final TopicStat stat;

  static const _tile = 36.0;
  static const textInset = _tile + RSpace.m;

  @override
  Widget build(BuildContext context) {
    final c = stat.category;
    final today = context.tr('{n} hoje', {'n': stat.today});
    return Pressable(
      pressedScale: 0.99,
      onTap: () => Routes.openTopic(c),
      semanticLabel: '${c.label}, $today, ${stat.delta}',
      child: ExcludeSemantics(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                IconTile(icon: c.icon, color: c.color, size: _tile),
                const SizedBox(width: RSpace.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(c.label, style: RText.body, maxLines: 1, overflow: TextOverflow.ellipsis),
                      Text(today, style: RText.footnote.withColor(RColors.textSecondary)),
                    ],
                  ),
                ),
                const SizedBox(width: RSpace.s),
                _Delta(stat.delta),
                const SizedBox(width: RSpace.xs),
                const Icon(TablerIcons.chevron_right, color: RColors.textTertiary, size: 18),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Variação do tópico ("+12%"): limão com seta pra cima quando sobe, cinza
/// com seta pra baixo quando cai, só o número quando fica igual.
class _Delta extends StatelessWidget {
  const _Delta(this.delta);
  final String delta;

  @override
  Widget build(BuildContext context) {
    final down = delta.startsWith('-');
    final flat = RegExp(r'^[+-]?0+%?$').hasMatch(delta);
    final color = flat ? RColors.textTertiary : (down ? RColors.textSecondary : RColors.radar);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!flat) ...[
          Icon(down ? TablerIcons.trending_down : TablerIcons.trending_up, color: color, size: 14),
          const SizedBox(width: 3),
        ],
        Text(
          delta,
          style: RText.footnoteEmph.copyWith(color: color, fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      ],
    );
  }
}

/// Pessoa em destaque: círculo com as iniciais e o nome curto embaixo.
class _PersonChip extends StatelessWidget {
  const _PersonChip({required this.person});
  final Person person;

  static const _size = 56.0;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: () => Routes.openSearch(person.fullName),
      semanticLabel: person.fullName,
      child: ExcludeSemantics(
        child: SizedBox(
          width: _size + RSpace.l,
          child: Column(
            children: [
              PersonAvatar(name: person.fullName, color: person.color, size: _size),
              const SizedBox(height: 6),
              Text(
                person.shortName,
                style: RText.caption1.withColor(RColors.textSecondary),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
