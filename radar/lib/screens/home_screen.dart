import 'dart:typed_data';

import '../l10n/app_copy.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../data/mock_repository.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../services/news_alerts.dart';
import '../services/news_widgets.dart';
import '../routes.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/bip.dart' show BipGlyph;
import '../widgets/charts.dart';
import '../widgets/news.dart';
import '../widgets/primitives.dart';
import 'explore_screen.dart' show ExploreStrip;

/// 05 · Agora (home)
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

/// Por que as notícias novas não chegaram.
enum _Problem { offline, slow }

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  /// Segundos até tentar de novo, a cada falha seguida.
  static const _retryAfter = [2, 5, 10, 20, 30];

  final _scroll = ScrollController();
  int _segment = 0;
  final List<Article> _items = [];
  HomeSummary? _home;
  String? _cursor;
  String? _error;
  DateTime _loadedAt = DateTime.now();
  bool _loading = true;
  bool _loadingMore = false;
  _Problem? _problem;
  int _failures = 0;
  Timer? _retryTimer;

  /// Cada carga tem um número; resposta de carga antiga é descartada.
  int _run = 0;
  bool _loadedOnce = false;

  /// false enquanto o topo na tela ainda é o guardado no aparelho.
  bool _homeFresh = false;
  DateTime _exploreAt = DateTime.now();
  int _pendingNew = 0;
  // Tópicos usados na última carga: se a pessoa seguir ou deixar de seguir um
  // tópico, o feed recarrega.
  Set<NewsCategory> _loadedTopics = {};
  Timer? _pollTimer;
  Timer? _bannerTimer;

  RadarRepository get _repo => Repo.instance;
  bool get _hasMore => _cursor != null;

  FeedFilter get _filter => FeedFilter.values[_segment];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_onScroll);
    _showSnapshot();
    _load();
    // Confere notícias novas com o app aberto (pílula "↑ 3 novas").
    _pollTimer =
        Timer.periodic(const Duration(seconds: 15), (_) => _checkNew());
    // Demonstração do banner urgente (só no mock, uma vez por sessão).
    final state = AppScope.read(context);
    if (_repo is MockRepository && !state.demoBannerShown) {
      state.demoBannerShown = true;
      _bannerTimer = Timer(const Duration(seconds: 5), () {
        final a = _repo.byId('banco-ataque');
        if (a != null) state.showBanner(a);
      });
    }
  }

  Future<void> _checkNew() async {
    if (!mounted || _loading || !_loadedOnce || _failures > 0) return;
    final state = AppScope.read(context);
    if (!_homeFresh) {
      unawaited(_loadHome(_run, state.showRumors, {...state.topics}));
    }
    try {
      final n = await _repo.newCount(
        since: _loadedAt,
        filter: _filter,
        topics: state.topics,
        showRumors: state.showRumors,
      );
      if (mounted && n != _pendingNew) setState(() => _pendingNew = n);
    } on RepoException {
      // Silencioso: a próxima tentativa resolve.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _retryTimer?.cancel();
    _pollTimer?.cancel();
    _bannerTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// Mostra na hora o que a pessoa viu por último, enquanto a rede responde.
  void _showSnapshot() {
    final state = AppScope.read(context);
    final snapshot = _repo.homeSnapshot(
        topics: state.topics, showRumors: state.showRumors);
    if (snapshot == null || snapshot.items.isEmpty) return;
    _items.addAll(snapshot.items);
    _cursor = snapshot.nextCursor;
    _home = snapshot.home;
    _loadedAt = snapshot.savedAt;
    _loading = false;
  }

  /// [byReader]: a pessoa pediu (puxou, tocou). Numa carga automática, a lista
  /// não muda embaixo de quem já rolou: as novas ficam na pílula.
  Future<void> _load({bool byReader = false}) async {
    final run = ++_run;
    _retryTimer?.cancel();
    final state = AppScope.read(context);
    final startedAt = DateTime.now();
    final topics = {...state.topics};
    final showRumors = state.showRumors;
    final filter = _filter;
    _loadedTopics = topics;
    final homeFuture = _loadHome(run, showRumors, topics);
    final FeedPage res;
    try {
      res = await _repo.feed(
          filter: filter, topics: topics, showRumors: showRumors);
    } on RepoException catch (e) {
      if (!mounted || run != _run) return;
      final unstable = (e.statusCode ?? 0) >= 500;
      _loadFailed(
          problem: e.offline && !e.slow
              ? _Problem.offline
              : e.slow || unstable
                  ? _Problem.slow
                  : null,
          message: e.message,
          byReader: byReader);
      return;
    }
    if (!mounted || run != _run) return;
    if (res.offline) {
      _loadFailed(
          problem: res.slow ? _Problem.slow : _Problem.offline,
          saved: res.items,
          byReader: byReader);
      return;
    }
    final recovered = _failures > 0;
    final reading = !byReader &&
        !_loading &&
        _items.isNotEmpty &&
        _scroll.hasClients &&
        _scroll.offset > 300;
    setState(() {
      if (reading) {
        final shown = {for (final a in _items) a.id};
        _pendingNew = res.items.where((a) => !shown.contains(a.id)).length;
      } else {
        _items
          ..clear()
          ..addAll(res.items);
        _cursor = res.nextCursor;
        _loadedAt = startedAt;
        _pendingNew = 0;
      }
      _problem = null;
      _failures = 0;
      _error = null;
      _loading = false;
      // Na primeira carga a faixa Explorar já buscou os próprios números.
      if (_loadedOnce || recovered) _exploreAt = startedAt;
      _loadedOnce = true;
    });
    // Perfil, alertas e semana também podem ter falhado na abertura.
    if (recovered) unawaited(state.refreshRemote());
    if (filter != FeedFilter.forYou) return;
    unawaited(_syncOutside(state, res.items));
    await homeFuture;
    if (!mounted || run != _run) return;
    await _repo.saveHomeSnapshot(
        HomeSnapshot(
            items: res.items,
            nextCursor: res.nextCursor,
            home: _home,
            savedAt: startedAt),
        topics: topics,
        showRumors: showRumors);
  }

  /// Mantém as notícias na tela e tenta de novo sozinho. O aviso só aparece se
  /// a segunda tentativa também falhar, ou se foi a pessoa que pediu.
  void _loadFailed(
      {required _Problem? problem,
      String? message,
      List<Article> saved = const [],
      required bool byReader}) {
    setState(() {
      _failures++;
      if (_loading || _items.isEmpty) {
        _items
          ..clear()
          ..addAll(saved);
        _cursor = null;
      }
      _error = switch (problem) {
        _ when _items.isNotEmpty => null,
        _Problem.offline => 'Sem conexão. Tentando de novo…',
        _Problem.slow =>
          'O NewsHertz está demorando para responder. Tentando de novo…',
        null => message,
      };
      if (byReader || _failures > 1 || _items.isEmpty) _problem = problem;
      _loading = false;
    });
    if (problem == null) return;
    final wait = _retryAfter[math.min(_failures, _retryAfter.length) - 1];
    _retryTimer = Timer(Duration(seconds: wait), _retry);
  }

  void _retry() {
    if (!mounted) return;
    // Em segundo plano não insiste; ao voltar, didChangeAppLifecycleState tenta.
    final life = WidgetsBinding.instance.lifecycleState;
    if (life == AppLifecycleState.paused || life == AppLifecycleState.hidden) {
      return;
    }
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _failures > 0) _load();
  }

  /// O que já está no feed não vira notificação, e os widgets mostram as
  /// mesmas manchetes do app.
  Future<void> _syncOutside(AppState state, List<Article> items) async {
    if (!NewsAlerts.supported) return;
    await NewsAlerts.saveTopics(state.topics.map((t) => t.slug));
    if (items.isEmpty) return;
    await NewsAlerts.markSeen(
        items.map((a) => a.publishedAt).reduce((a, b) => a.isAfter(b) ? a : b));
    await NewsWidgets.update([
      for (final a in items)
        NewsItem(
          id: a.id,
          title: a.title,
          synopsis: a.summary.isEmpty ? '' : a.summary.first,
          publisher: a.sources.isEmpty ? a.kickerLabel : a.sources.first.name,
          category: a.category.slug,
          publishedAt: a.publishedAt,
        ),
    ]);
  }

  /// Sem conexão, mantém o topo que já estava na tela.
  Future<void> _loadHome(
      int run, bool showRumors, Set<NewsCategory> topics) async {
    try {
      final home = await _repo.home(showRumors: showRumors, topics: topics);
      if (!mounted || run != _run) return;
      setState(() {
        _home = home;
        _homeFresh = true;
      });
    } on RepoException {
      if (mounted && run == _run) _homeFresh = false;
    }
  }

  Future<void> _refresh() async {
    setState(() => _pendingNew = 0);
    await _load(byReader: true);
  }

  void _onScroll() {
    if (_scroll.position.extentAfter < 600 &&
        !_loading &&
        !_loadingMore &&
        _hasMore) {
      _loadMore();
    }
  }

  Future<void> _loadMore() async {
    final state = AppScope.read(context);
    final run = _run;
    setState(() => _loadingMore = true);
    try {
      final res = await _repo.feed(
        cursor: _cursor,
        filter: _filter,
        topics: state.topics,
        showRumors: state.showRumors,
      );
      if (!mounted) return;
      setState(() {
        _loadingMore = false;
        // A lista foi trocada enquanto esta página vinha.
        if (run != _run) return;
        _items.addAll(res.items);
        _cursor = res.nextCursor;
      });
    } on RepoException {
      // Mantém o cursor; rolar de novo tenta outra vez.
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _showNew() async {
    setState(() => _pendingNew = 0);
    unawaited(_scroll.animateTo(0,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic));
    await _load(byReader: true);
  }

  void _setSegment(int i) {
    setState(() {
      _segment = i;
      _loading = true;
    });
    _load(byReader: true);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (!setEquals(state.topics, _loadedTopics)) {
      _loadedTopics = {...state.topics};
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load(byReader: true);
      });
    }
    final top = MediaQuery.paddingOf(context).top;
    final wide = MediaQuery.sizeOf(context).width >= 900;

    final home = _home;
    final hero = home?.hero;
    final insights = home == null
        ? null
        : IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                    child: _AdvantageCard(minutes: state.week.avgLeadMinutes)),
                const SizedBox(width: 12),
                Expanded(child: _TrendingCard(trending: home.trending)),
              ],
            ),
          );

    return Stack(
      children: [
        SafeArea(
          bottom: false,
          child: CustomScrollView(
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics()),
            slivers: [
              CupertinoSliverRefreshControl(
                onRefresh: _refresh,
                refreshTriggerPullDistance: 140,
                refreshIndicatorExtent: 104,
                // O indicador aparece abaixo do cabeçalho flutuante.
                builder: (context, mode, pulled, trigger, extent) => Padding(
                  padding: const EdgeInsets.only(top: 50),
                  child: CupertinoSliverRefreshControl.buildRefreshIndicator(
                      context, mode, pulled, trigger, extent),
                ),
              ),
              // Lugar do cabeçalho, que flutua sobre a lista.
              const SliverToBoxAdapter(
                  child: SizedBox(height: 6 + RSize.minTap)),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(20, wide ? 28 : 18, 20, 0),
                sliver: SliverList.list(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Semantics(
                              header: true,
                              child: Text(context.newsGreeting(state.firstName),
                                  style: wide
                                      ? RText.title1.copyWith(fontSize: 44)
                                      : RText.title1)),
                        ),
                        CircleButton(
                            icon: Icons.search,
                            label: context
                                .tr('Buscar empresas, pessoas e tópicos'),
                            onTap: Routes.openSearch),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(Icons.bolt,
                            size: 16, color: RColors.textSecondary),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _home == null || (!_homeFresh && _problem == null)
                                ? context.tr('Atualizando…')
                                : context.tr(
                                    _home!.scoopsSinceLastNight == 1
                                        ? '{n} furo desde ontem à noite'
                                        : '{n} furos desde ontem à noite',
                                    {'n': _home!.scoopsSinceLastNight}),
                            style: RText.subheadline
                                .withColor(RColors.textSecondary),
                          ),
                        ),
                      ],
                    ),
                    if (_problem != null && _items.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _SavedNotice(slow: _problem == _Problem.slow)
                    ],
                    if (insights != null) ...[
                      const SizedBox(height: 20),
                      if (wide && hero != null)
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(flex: 3, child: HeroCard(article: hero)),
                              const SizedBox(width: 16),
                              Expanded(flex: 2, child: insights),
                            ],
                          ),
                        )
                      else ...[
                        if (hero != null) ...[
                          HeroCard(article: hero),
                          const SizedBox(height: 14),
                        ],
                        insights,
                      ],
                    ],
                    const SizedBox(height: 14),
                    const _BriefingCard(),
                    const SizedBox(height: 22),
                    // Com chave, não recomeça quando o topo chega e a empurra.
                    ExploreStrip(
                        key: const ValueKey('explorar'),
                        refreshedAt: _exploreAt),
                    const SizedBox(height: 24),
                    SectionHeader(
                      'Últimas',
                      action: 'Ver tudo',
                      onAction: () =>
                          Routes.openList('Últimas', List.of(_items)),
                    ),
                  ],
                ),
              ),
              if (_loading)
                const SliverPadding(
                    padding: RSize.screenPadding,
                    sliver: SliverToBoxAdapter(child: FeedSkeleton()))
              else if (_error != null && _items.isEmpty)
                SliverToBoxAdapter(
                  child: EmptyState(
                    icon: _problem == _Problem.slow
                        ? Icons.hourglass_empty
                        : Icons.wifi_off,
                    title: _error!,
                    message: 'Puxe pra tentar de novo.',
                    actionLabel: 'Tentar de novo',
                    onAction: () {
                      setState(() => _loading = true);
                      _load(byReader: true);
                    },
                  ),
                )
              else if (_items.isEmpty)
                SliverToBoxAdapter(
                  child: EmptyState(
                    icon: Icons.bolt,
                    title: _segment == 2
                        ? 'Siga tópicos pra montar este feed'
                        : 'Nada novo por aqui',
                    message: _segment == 2
                        ? 'Escolha o que te interessa e a gente avisa primeiro.'
                        : 'Puxe pra atualizar. A IA segue vasculhando as fontes.',
                    actionLabel: _segment == 2 ? 'Escolher tópicos' : null,
                    onAction: _segment == 2
                        ? () => Routes.push(Routes.editTopics)
                        : null,
                  ),
                )
              else
                SliverPadding(
                  padding: RSize.screenPadding,
                  sliver: SliverList.builder(
                    itemCount: _items.length + 1,
                    itemBuilder: (context, i) {
                      if (i == _items.length) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 20),
                          child: _loadingMore
                              ? const CupertinoActivityIndicator()
                              : (_hasMore
                                  ? const SizedBox.shrink()
                                  : Text(
                                      'Você está em dia.',
                                      textAlign: TextAlign.center,
                                      style: RText.footnote
                                          .withColor(RColors.textTertiary),
                                    )),
                        );
                      }
                      return Padding(
                        padding: EdgeInsets.zero,
                        child: NewsRow(article: _items[i]),
                      );
                    },
                  ),
                ),
              SliverToBoxAdapter(
                  child: SizedBox(height: RSize.tabClearance(context) + 58)),
            ],
          ),
        ),
        Positioned(
          top: top + 6,
          left: RSpace.screen,
          right: RSpace.screen,
          child: _Header(
            initials: state.initials,
            avatar: state.userAvatar,
            segment: _segment,
            onSegment: _setSegment,
            unread: state.unreadAlerts,
          ),
        ),
        Positioned(
          top: top + 58,
          left: 0,
          right: 0,
          child: Center(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: ScaleTransition(scale: anim, child: child),
              ),
              child: _pendingNew > 0
                  ? _NewItemsPill(
                      key: const ValueKey('pill'),
                      count: _pendingNew,
                      onTap: _showNew)
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(
      {required this.initials,
      this.avatar,
      required this.segment,
      required this.onSegment,
      required this.unread});
  final String initials;
  final Uint8List? avatar;
  final int segment;
  final ValueChanged<int> onSegment;
  final int unread;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Semantics(
            label: 'Seu perfil',
            child: InitialsAvatar(initials, size: 36, photo: avatar)),
        Expanded(
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: SegmentedPill(
                segments: const ['Pra você', 'Urgente', 'Seguindo'],
                index: segment,
                onChanged: onSegment,
              ),
            ),
          ),
        ),
        CircleButton(
          icon: Icons.notifications_none,
          label: 'Alertas',
          badge: unread > 0,
          onTap: Routes.openAlerts,
        ),
      ],
    );
  }
}

/// Card de destaque (raio 28). Escala 0,98 ao tocar.
class HeroCard extends StatelessWidget {
  const HeroCard({super.key, required this.article});
  final Article article;

  @override
  Widget build(BuildContext context) {
    final dark = RColors.textSecondary;
    return Pressable(
      pressedScale: 0.98,
      onTap: () => Routes.openArticle(article.id),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
            color: RColors.bgCard,
            border: Border.all(color: const Color(0x14FFFFFF)),
            borderRadius: BorderRadius.circular(RRadius.hero)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    article.category.label,
                    style: RText.footnoteEmph.withColor(dark),
                  ),
                ),
                const SizedBox(width: 8),
                Text(context.newsTime(article.publishedAt),
                    style: RText.footnoteEmph.withColor(dark)),
              ],
            ),
            const SizedBox(height: 14),
            if (article.firstInBrazil) ...[
              const FirstBadge(),
              const SizedBox(height: 8),
            ] else if (article.possibleScoop) ...[
              const PossibleScoopPill(),
              const SizedBox(height: 8),
            ],
            NewsHeadline(article,
                style: RText.title1.copyWith(fontSize: 26, height: 1.18)),
            const SizedBox(height: 18),
            Row(
              children: [
                AvatarStack(
                  items: [
                    for (final s in article.sources
                        .where((s) => s.name.isNotEmpty)
                        .take(3))
                      (s.name.substring(0, 1), s.color)
                  ],
                  size: 22,
                  borderColor: RColors.bgCard,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.tr('{n} fontes · {min} min', {
                      'n': article.sourceCount,
                      'min': article.readingMinutes
                    }),
                    style: RText.footnoteEmph.withColor(dark),
                  ),
                ),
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
    );
  }
}

/// Entrada do briefing em áudio do dia.
class _BriefingCard extends StatelessWidget {
  const _BriefingCard();

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Pressable(
          pressedScale: 0.98,
          onTap: () => Routes.push(Routes.briefing),
          child: RCard(
            child: Row(children: [
              const BipGlyph(size: 30, color: RColors.radar),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(context.tr('Briefing do Bip'), style: RText.headline),
                    const SizedBox(height: 2),
                    Text(context.tr('As notícias do seu dia, em áudio.'),
                        style: RText.footnote.withColor(RColors.textSecondary)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              const Icon(Icons.headphones, size: 22, color: RColors.radar),
            ]),
          ),
        ),
      );
}

class _AdvantageCard extends StatelessWidget {
  const _AdvantageCard({required this.minutes});
  final int minutes;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label:
          'Sua vantagem: $minutes minutos à frente da imprensa brasileira, em média',
      child: ExcludeSemantics(
        child: RCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.tr('Sua vantagem'),
                  style: RText.footnote.withColor(RColors.textSecondary)),
              const SizedBox(height: 12),
              // Uma hora em pontos: um por minuto de vantagem.
              Wrap(spacing: 5, runSpacing: 5, children: [
                for (var i = 0; i < 60; i++)
                  Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                          color:
                              i < minutes ? RColors.radar : RColors.bgControl,
                          borderRadius: BorderRadius.circular(2))),
              ]),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text('$minutes', style: RText.bigNumber),
                  const SizedBox(width: 4),
                  Text('min',
                      style: RText.callout.withColor(RColors.textSecondary)),
                ],
              ),
              const SizedBox(height: 4),
              Text(context.tr('à frente da imprensa BR, em média'),
                  style: RText.caption1.withColor(RColors.textSecondary)),
            ],
          ),
        ),
      ),
    );
  }
}

class _TrendingCard extends StatelessWidget {
  const _TrendingCard({required this.trending});
  final TrendingTag trending;

  @override
  Widget build(BuildContext context) {
    final t = trending;
    return Pressable(
      pressedScale: 0.98,
      semanticLabel: 'Em alta hoje: ${t.tag}, ${t.count} matérias',
      onTap: () => Routes.openSearch(t.tag),
      child: RCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.tr('Em alta hoje'),
                style: RText.footnote.withColor(RColors.textSecondary)),
            const SizedBox(height: 8),
            Text('#${t.tag}',
                style: RText.headline,
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
            const Spacer(),
            const SizedBox(height: 12),
            MiniBars(
                highlightColor: RColors.textPrimary,
                values: t.perDay,
                highlight: t.perDay.length - 1,
                height: 62),
            const SizedBox(height: 10),
            Row(
              children: [
                const Icon(Icons.trending_up,
                    size: 14, color: RColors.textSecondary),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '${t.count} matérias',
                    style: RText.caption1Emph.withColor(RColors.textSecondary),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _NewItemsPill extends StatelessWidget {
  const _NewItemsPill({super.key, required this.count, required this.onTap});
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      haptic: true,
      semanticLabel: '$count notícias novas. Toque pra ver.',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: RColors.radar,
          borderRadius: BorderRadius.circular(RRadius.pill),
          boxShadow: const [
            BoxShadow(
                color: Color(0x66000000), blurRadius: 16, offset: Offset(0, 6))
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.arrow_upward, size: 16, color: RColors.onRadar),
            const SizedBox(width: 4),
            Text(context.tr('{n} novas', {'n': count}),
                style: RText.footnoteEmph.withColor(RColors.onRadar)),
          ],
        ),
      ),
    );
  }
}

class _SavedNotice extends StatelessWidget {
  const _SavedNotice({required this.slow});

  /// Lentidão não é falta de internet: o texto e o ícone dizem qual foi.
  final bool slow;

  @override
  Widget build(BuildContext context) {
    return RCard(
      color: RColors.bgElevated,
      radius: 16,
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Icon(slow ? Icons.hourglass_empty : Icons.wifi_off,
              color: RColors.textSecondary, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
                context.tr(slow
                    ? 'O NewsHertz está demorando para responder. Mostrando as últimas notícias salvas.'
                    : 'Sem conexão. Mostrando as últimas notícias salvas.'),
                style: RText.footnote),
          ),
        ],
      ),
    );
  }
}
