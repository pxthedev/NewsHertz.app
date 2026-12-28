import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../routes.dart';
import '../services/analytics.dart';
import '../services/pro_checkout.dart';
import '../sheets/ai_consent_sheet.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/article_audio_player.dart';
import '../widgets/bip.dart' show BipGlyph;
import '../widgets/news.dart' show Thumbnail;
import '../widgets/primitives.dart';

/// Briefing do Bip: o áudio do dia, com as notícias como capítulos.
class BriefingScreen extends StatefulWidget {
  const BriefingScreen({super.key, this.pollEvery = const Duration(seconds: 5)});
  final Duration pollEvery;

  @override
  State<BriefingScreen> createState() => _BriefingScreenState();
}

class _BriefingScreenState extends State<BriefingScreen> {
  static const _speeds = [1.0, 1.25, 1.5, 2.0];

  /// Cerca de 10 minutos esperando a narração.
  static const _maxPolls = 120;

  Briefing? _briefing;
  String? _error;
  bool _asking = false;
  Timer? _poll;
  int _polls = 0;

  AudioEngine? _engine;
  final _subs = <StreamSubscription<Object?>>[];
  bool _loadingAudio = false;
  bool _audioFailed = false;
  bool _playing = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  int _speed = 0;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _closeAudio();
    super.dispose();
  }

  void _closeAudio() {
    for (final sub in _subs) {
      sub.cancel();
    }
    _subs.clear();
    AudioFocus.release(_engine);
    _engine?.dispose();
    _engine = null;
  }

  Future<void> _ask({bool request = false}) async {
    _poll?.cancel();
    setState(() {
      _asking = true;
      _error = null;
    });
    try {
      final briefing = await Repo.instance.briefing(request: request);
      if (!mounted) return;
      setState(() => _briefing = briefing);
      if (briefing.state == BriefingState.generating) _wait();
    } on RepoException catch (e) {
      if (!mounted) return;
      // Falha momentânea no meio da espera: tenta de novo.
      if (_briefing?.state == BriefingState.generating && !request) {
        _wait();
      } else {
        setState(() => _error = e.message);
      }
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  void _wait() {
    if (++_polls > _maxPolls) {
      setState(() => _briefing = const Briefing(BriefingState.failed));
      return;
    }
    _poll = Timer(widget.pollEvery, _ask);
  }

  /// O toque em ouvir é o pedido: é ele que deixa o de amanhã pronto cedo.
  Future<void> _listen({bool rebuild = false}) async {
    if (_asking || _loadingAudio) return;
    if (!await ensureAiConsent(context) || !mounted) return;
    if (rebuild) {
      _closeAudio();
      setState(() {
        _playing = false;
        _position = _duration = Duration.zero;
      });
    }
    _polls = 0;
    await _ask(request: true);
    if (mounted && _error == null && _briefing?.state == BriefingState.ready) {
      await _play();
    }
  }

  Future<void> _play({Duration? from}) async {
    final briefing = _briefing;
    if (briefing?.url == null || _loadingAudio) return;
    if (_engine case final engine?) {
      if (from != null) await engine.seek(from);
      return AudioFocus.play(engine);
    }
    setState(() {
      _loadingAudio = true;
      _audioFailed = false;
    });
    final engine = _engine = ArticleAudioPlayer.engineFactory();
    try {
      final loaded = await engine.load(briefing!.url!);
      if (!mounted) return;
      _subs
        ..add(engine.position.listen((p) {
          if (mounted) setState(() => _position = p);
        }))
        ..add(engine.playing.listen((p) {
          if (mounted) setState(() => _playing = p);
        }))
        ..add(engine.completed.listen((done) async {
          if (!done || !mounted) return;
          await engine.pause();
          await engine.seek(Duration.zero);
        }));
      setState(() {
        _loadingAudio = false;
        _duration =
            loaded ?? Duration(seconds: briefing.durationSeconds ?? 0);
      });
      await engine.setSpeed(_speeds[_speed]);
      if (from != null) await engine.seek(from);
      await AudioFocus.play(engine);
      Analytics.log('briefing_played', {'stories': briefing.stories});
    } on Object catch (e) {
      debugPrint('[briefing] falha ao carregar: $e');
      if (!mounted) return;
      _closeAudio();
      setState(() {
        _loadingAudio = false;
        _audioFailed = true;
      });
    }
  }

  void _toggle() {
    if (_engine == null) {
      _listen();
    } else {
      _playing ? _engine!.pause() : _play();
    }
  }

  void _nextSpeed() {
    setState(() => _speed = (_speed + 1) % _speeds.length);
    _engine?.setSpeed(_speeds[_speed]);
  }

  /// Tocar numa notícia antes de ouvir também conta como ouvir.
  Future<void> _playChapter(BriefingChapter chapter) async {
    if (_engine == null) {
      if (!await ensureAiConsent(context) || !mounted) return;
      unawaited(_registerListen());
    }
    await _play(from: chapter.start);
  }

  Future<void> _registerListen() async {
    try {
      await Repo.instance.briefing(request: true);
    } on RepoException {
      // Só avisa o servidor; o áudio de hoje já está pronto.
    }
  }

  /// Notícia que está tocando (a abertura não é de nenhuma).
  int get _current => _engine == null
      ? -1
      : _briefing!.chapters.lastIndexWhere((c) => c.start <= _position);

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final briefing = _briefing;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                  20, 4, 20, MediaQuery.paddingOf(context).bottom + 40),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: CircleButton(
                      icon: Icons.chevron_left,
                      label: 'Voltar',
                      onTap: () => Navigator.of(context).pop()),
                ),
                const SizedBox(height: RSpace.s),
                Row(children: [
                  const BipGlyph(size: 34, color: RColors.radar),
                  const SizedBox(width: RSpace.m),
                  Expanded(
                    child: Semantics(
                        header: true,
                        child: Text(context.tr('Briefing do Bip'),
                            style: RText.largeTitle)),
                  ),
                ]),
                const SizedBox(height: RSpace.s),
                Text(
                    context.tr(
                        'As principais notícias das últimas 24 horas nos seus tópicos.'),
                    style: RText.subheadline.withColor(RColors.textSecondary)),
                const SizedBox(height: RSpace.xl),
                ..._body(context, briefing),
                if (briefing != null &&
                    briefing.state != BriefingState.unavailable)
                  ..._plan(context, state, briefing),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _body(BuildContext context, Briefing? briefing) {
    if (_error case final error?) {
      return [
        EmptyState(
            icon: Icons.wifi_off,
            title: error,
            actionLabel: 'Tentar de novo',
            onAction: _ask)
      ];
    }
    if (briefing == null) return [_waiting(context, 'Carregando…')];
    switch (briefing.state) {
      case BriefingState.none:
        return [
          if (_asking)
            _waiting(context, 'Preparando o áudio…')
          else
            RButton('Ouvir o briefing de hoje',
                icon: Icons.play_arrow, onPressed: _listen),
        ];
      case BriefingState.generating:
        return [
          _waiting(context,
              'O Bip está narrando as notícias. Pode levar alguns minutos.')
        ];
      case BriefingState.failed:
        return [
          EmptyState(
              icon: Icons.headphones,
              title: 'Não deu para preparar o briefing',
              message: 'Espere uns minutos e tente de novo.',
              actionLabel: 'Tentar de novo',
              onAction: _asking ? null : _listen)
        ];
      case BriefingState.empty:
        return [
          EmptyState(
              icon: Icons.auto_awesome,
              title: 'Nada novo nos seus tópicos',
              message: 'Siga mais tópicos para ter um briefing todo dia.',
              actionLabel: 'Escolher tópicos',
              onAction: () async {
                await Routes.push(Routes.editTopics);
                if (mounted) await _ask();
              })
        ];
      case BriefingState.unavailable:
        return const [
          EmptyState(
              icon: Icons.headphones,
              title: 'Briefing indisponível agora',
              message: 'Tente de novo mais tarde.')
        ];
      case BriefingState.ready:
        return [_player(context, briefing), ..._chapters(context, briefing)];
    }
  }

  Widget _waiting(BuildContext context, String text) => RCard(
        child: Row(children: [
          const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                  strokeWidth: 2, color: RColors.radar)),
          const SizedBox(width: RSpace.m),
          Expanded(
              child: Text(context.tr(text),
                  style: RText.subheadline.withColor(RColors.textSecondary))),
        ]),
      );

  Widget _player(BuildContext context, Briefing briefing) {
    final total = _duration > Duration.zero
        ? _duration
        : Duration(seconds: briefing.durationSeconds ?? 0);
    final speed = _speeds[_speed]
        .toString()
        .replaceAll(RegExp(r'\.0$'), '')
        .replaceAll('.', ',');
    void skip(int seconds) {
      final to = _position + Duration(seconds: seconds);
      _engine?.seek(
          to < Duration.zero ? Duration.zero : (to > total ? total : to));
    }

    return RCard(
      child: Column(
        children: [
          AudioProgress(
              position: _position,
              duration: total,
              onSeek: (to) => _engine?.seek(to)),
          Row(
            children: [
              const SizedBox(width: 48),
              const Spacer(),
              IconButton(
                tooltip: context.tr('Voltar 10 segundos'),
                icon: const Icon(Icons.replay_10),
                color: RColors.textPrimary,
                onPressed: _engine == null ? null : () => skip(-10),
              ),
              const SizedBox(width: 6),
              Pressable(
                onTap: _toggle,
                semanticLabel: context.tr(_playing ? 'Pausar' : 'Ouvir'),
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: const BoxDecoration(
                      color: RColors.radar, shape: BoxShape.circle),
                  child: _loadingAudio || _asking
                      ? const Padding(
                          padding: EdgeInsets.all(18),
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: RColors.onRadar))
                      : Icon(_playing ? Icons.pause : Icons.play_arrow,
                          color: RColors.onRadar, size: 32),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: context.tr('Avançar 10 segundos'),
                icon: const Icon(Icons.forward_10),
                color: RColors.textPrimary,
                onPressed: _engine == null ? null : () => skip(10),
              ),
              const Spacer(),
              SizedBox(
                width: 48,
                child: TextButton(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  onPressed: _nextSpeed,
                  child: Text('${speed}x', style: RText.footnoteEmph),
                ),
              ),
            ],
          ),
          if (_audioFailed)
            Text(context.tr('Não deu para tocar'),
                style: RText.footnote.withColor(RColors.textSecondary)),
        ],
      ),
    );
  }

  List<Widget> _chapters(BuildContext context, Briefing briefing) {
    final current = _current;
    return [
      const SizedBox(height: RSpace.xl),
      const SectionHeader('Neste briefing'),
      for (final (i, chapter) in briefing.chapters.indexed) ...[
        if (i > 0) const HairlineDivider(),
        Row(
          children: [
            Expanded(
              child: MergeSemantics(
                child: Pressable(
                  pressedScale: 0.99,
                  onTap: () => _playChapter(chapter),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      children: [
                        Thumbnail(
                            category: chapter.category,
                            imageUrls: [
                              if (chapter.imageUrl case final url?) url
                            ],
                            width: 56,
                            height: 56),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(chapter.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: RText.subheadlineEmph.withColor(
                                      i == current
                                          ? RColors.radar
                                          : RColors.textPrimary)),
                              const SizedBox(height: 4),
                              Text(audioClock(chapter.start),
                                  style: RText.footnote
                                      .withColor(RColors.textSecondary)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: context.tr('Abrir matéria'),
              icon: const Icon(Icons.chevron_right,
                  color: RColors.textTertiary),
              onPressed: () => Routes.openArticle(chapter.articleId),
            ),
          ],
        ),
      ],
    ];
  }

  /// Convite do Pro no grátis; quem assinou depois de ouvir a versão curta
  /// monta a completa.
  List<Widget> _plan(BuildContext context, AppState state, Briefing briefing) {
    if (briefing.pro) return const [];
    if (state.isPro) {
      return [
        if (briefing.state == BriefingState.ready) ...[
          const SizedBox(height: RSpace.xl),
          RButton('Montar a versão completa',
              kind: RButtonKind.secondary,
              onPressed: _asking ? null : () => _listen(rebuild: true)),
        ],
      ];
    }
    return [
      const SizedBox(height: RSpace.xl),
      RCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.tr('Briefing completo no Pro'), style: RText.headline),
            const SizedBox(height: 4),
            Text(
                context.tr(
                    'No plano grátis são até 3 notícias por dia. No Pro, até 8.'),
                style: RText.footnote.withColor(RColors.textSecondary)),
            const SizedBox(height: RSpace.m),
            RButton('Assinar o Pro',
                kind: RButtonKind.secondary,
                height: RSize.minTap,
                onPressed: () => openProCheckout(context)),
          ],
        ),
      ),
    ];
  }
}
