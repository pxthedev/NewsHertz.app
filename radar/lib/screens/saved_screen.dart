import '../widgets/news.dart';

import '../l10n/app_copy.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../routes.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../sheets/ai_consent_sheet.dart';
import '../widgets/audio_playlist.dart';
import '../widgets/charts.dart';
import '../widgets/primitives.dart';

/// 10 · Salvos
class SavedScreen extends StatefulWidget {
  const SavedScreen({super.key});

  @override
  State<SavedScreen> createState() => _SavedScreenState();
}

class _SavedScreenState extends State<SavedScreen> {
  /// 0 ler depois · 1 lidos · 2 playlist de áudios
  int _tab = 0;
  bool get _showRead => _tab == 1;
  bool get _showPlaylist => _tab == 2;

  /// Fica aqui para continuar tocando quando o leitor troca de aba.
  late final _player =
      PlaylistPlayer(() => mounted ? AppScope.read(context).playlist : const []);

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  final Set<String> _requested = {};

  /// Salvos vindos do servidor (ou de outro aparelho) podem não estar em memória ainda.
  void _fetchMissing(List<String> ids) {
    final missing = ids
        .where(
            (id) => Repo.instance.byId(id) == null && !_requested.contains(id))
        .toList();
    if (missing.isEmpty) return;
    _requested.addAll(missing);
    Repo.instance.articles(missing).then((_) {
      if (mounted) setState(() {});
    }, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final top = MediaQuery.paddingOf(context).top;
    final playlist = state.playlist;
    _fetchMissing([
      ...state.savedIds,
      for (final item in playlist) item.articleId,
    ]);
    final listenMin = (playlist.fold<int>(0,
                (sum, item) => sum + (item.audio.durationSeconds ?? 0)) /
            60)
        .ceil();
    final all =
        state.savedIds.map(Repo.instance.byId).whereType<Article>().toList();
    final archived = state.archivedIds;
    final list = all
        .where((article) => archived.contains(article.id) == _showRead)
        .toList();
    final readMin =
        list.fold<int>(0, (sum, article) => sum + article.readingMinutes);

    // A leitura mais adiantada ganha destaque para ser retomada.
    double progressOf(Article a) => state.readProgress[a.id] ?? 0;
    final started = _showRead
        ? <Article>[]
        : list.where((a) => progressOf(a) > 0 && progressOf(a) < 1).toList()
      ..sort((a, b) => progressOf(b).compareTo(progressOf(a)));
    final resume = started.firstOrNull;
    final rows = list.where((a) => a != resume).toList();

    return ListView(
      padding:
          EdgeInsets.fromLTRB(20, top + 8, 20, RSize.tabClearance(context)),
      children: [
        Semantics(
            header: true,
            child: Text(context.tr('Salvos'), style: RText.largeTitle)),
        if (_showPlaylist && playlist.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            [
              context.tr(playlist.length == 1 ? '{n} áudio' : '{n} áudios',
                  {'n': playlist.length}),
              if (listenMin > 0)
                context.tr('{n} min para ouvir', {'n': listenMin}),
            ].join(' · '),
            style: RText.subheadline.withColor(RColors.textSecondary),
          ),
        ],
        if (!_showPlaylist && list.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            [
              context.tr(list.length == 1 ? '{n} matéria' : '{n} matérias',
                  {'n': list.length}),
              if (!_showRead) context.tr('{n} min de leitura', {'n': readMin}),
            ].join(' · '),
            style: RText.subheadline.withColor(RColors.textSecondary),
          ),
        ],
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: SegmentedPill(
            segments: const ['Ler depois', 'Lidos', 'Playlist'],
            index: _tab,
            onChanged: (i) => setState(() => _tab = i),
          ),
        ),
        const SizedBox(height: 18),
        if (_showPlaylist)
          AudioPlaylistView(player: _player)
        else if (list.isEmpty)
          EmptyState(
            icon: _showRead ? Icons.done_all : Icons.bookmark_border,
            title: _showRead
                ? 'O que você terminar de ler fica aqui'
                : 'Salve matérias pra ler depois',
            message: _showRead
                ? 'Arraste uma matéria salva pro lado pra marcar como lida.'
                : 'Toque no marcador de qualquer matéria. Ela fica disponível mesmo sem internet.',
          )
        else ...[
          if (resume != null) ...[
            _swipeable(
                state,
                resume,
                _ResumeCard(
                    article: resume, progress: progressOf(resume))),
            const SizedBox(height: 10),
          ],
          for (final (i, a) in rows.indexed)
            if (_showRead)
              _SavedRow(
                  article: a, progress: 1, showDivider: i < rows.length - 1)
            else
              _swipeable(
                  state,
                  a,
                  _SavedRow(
                      article: a,
                      progress: progressOf(a),
                      showDivider: i < rows.length - 1)),
        ],
      ],
    );
  }

  /// Arrastar para o lado marca a matéria como lida.
  Widget _swipeable(AppState state, Article a, Widget child) => Dismissible(
        key: ValueKey('saved-${a.id}'),
        direction: DismissDirection.endToStart,
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 24),
          decoration: BoxDecoration(
            color: RColors.bgElevated,
            borderRadius: BorderRadius.circular(RRadius.card),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.archive_outlined, color: RColors.radar),
              const SizedBox(width: 6),
              Text(context.tr('Arquivar'),
                  style: RText.subheadlineEmph.withColor(RColors.radar)),
            ],
          ),
        ),
        onDismissed: (_) {
          state.archive(a.id);
          state.showToast('Movida pra lidos',
              actionLabel: 'Desfazer', onAction: () => state.unarchive(a.id));
        },
        child: child,
      );
}

String _remaining(BuildContext context, Article article, double progress) =>
    progress >= 1
        ? context.tr('Lida')
        : progress > 0
            ? context.tr(
                '{n} min restantes', {'n': article.remainingMinutes(progress)})
            : '${article.readingMinutes} min';

/// "Continue lendo": a foto se dissolve no card, com o quanto já foi lido.
class _ResumeCard extends StatelessWidget {
  const _ResumeCard({required this.article, required this.progress});
  final Article article;
  final double progress;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Pressable(
        pressedScale: 0.98,
        onTap: () => Routes.openArticle(article.id, source: 'feed'),
        child: RCard(
          radius: RRadius.hero,
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(RRadius.hero - 1)),
                child: SizedBox(
                  height: 132,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CoverImage(
                        urls: article.imageUrls,
                        cacheWidth: (MediaQuery.sizeOf(context).width *
                                MediaQuery.devicePixelRatioOf(context))
                            .round(),
                        loading: CategoryArt(
                            category: article.category, fadeTo: RColors.bgCard),
                        fallback: CategoryArt(
                            category: article.category,
                            iconSize: 44,
                            fadeTo: RColors.bgCard),
                      ),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: [0.35, 1],
                            colors: [Color(0x00151518), RColors.bgCard],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(context.tr('Continue lendo'),
                        style:
                            RText.footnote.withColor(RColors.textSecondary)),
                    const SizedBox(height: 6),
                    NewsHeadline(article, style: RText.title2),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              LinearBar(value: progress, height: 4),
                              const SizedBox(height: 8),
                              Text(_remaining(context, article, progress),
                                  style: RText.footnote
                                      .withColor(RColors.textSecondary)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 20),
                        Container(
                          width: 44,
                          height: 44,
                          decoration: const BoxDecoration(
                              color: RColors.radar, shape: BoxShape.circle),
                          child: const Icon(Icons.north_east,
                              color: RColors.onRadar, size: 22),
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

/// Manda o áudio da matéria salva para a playlist.
class _PlaylistToggle extends StatelessWidget {
  const _PlaylistToggle({required this.article});
  final Article article;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final kept = state.inPlaylist(article.id);
    return IconButton(
      tooltip: context.tr(kept ? 'Remover da playlist' : 'Salvar na playlist'),
      icon: Icon(kept ? Icons.playlist_add_check : Icons.playlist_add,
          size: 22, color: kept ? RColors.radar : RColors.textSecondary),
      onPressed: () async {
        if (kept) return state.removeFromPlaylist(article.id);
        if (await ensureAiConsent(context)) {
          await state.addToPlaylist(article.id);
        }
      },
    );
  }
}

class _SavedRow extends StatelessWidget {
  const _SavedRow(
      {required this.article,
      required this.progress,
      required this.showDivider});
  final Article article;
  final double progress;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final row = MergeSemantics(
      child: Pressable(
        pressedScale: 0.99,
        onTap: () => Routes.openArticle(article.id, source: 'feed'),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CategoryMeta(article: article, showTime: false),
                    const SizedBox(height: 4),
                    NewsHeadline(article,
                        style: RText.headline,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        if (progress >= 1) ...[
                          const Icon(Icons.check_rounded,
                              size: 16, color: RColors.radar),
                          const SizedBox(width: 4),
                        ] else if (progress > 0) ...[
                          SizedBox(
                              width: 56,
                              child: LinearBar(
                                  value: progress,
                                  color: RColors.textPrimary)),
                          const SizedBox(width: 8),
                        ],
                        Flexible(
                          child: Text(_remaining(context, article, progress),
                              style: RText.footnote
                                  .withColor(RColors.textSecondary)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Thumbnail(
                  category: article.category,
                  imageUrls: article.imageUrls,
                  hasVideo: article.video != null),
            ],
          ),
        ),
      ),
    );
    return Container(
      decoration: BoxDecoration(
        border: showDivider
            ? const Border(
                bottom: BorderSide(color: RColors.separator, width: 0.5))
            : null,
      ),
      child: Row(
        children: [Expanded(child: row), _PlaylistToggle(article: article)],
      ),
    );
  }
}
