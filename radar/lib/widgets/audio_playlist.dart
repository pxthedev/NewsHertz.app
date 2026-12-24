import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../routes.dart';
import '../services/analytics.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import 'article_audio_player.dart';
import 'news.dart';
import 'primitives.dart';

/// Toca a playlist: quando um áudio acaba, começa o próximo que está pronto.
class PlaylistPlayer extends ChangeNotifier {
  PlaylistPlayer(this._items);

  /// A playlist como está agora (muda enquanto toca).
  final List<PlaylistItem> Function() _items;

  static const speeds = [1.0, 1.25, 1.5, 2.0];

  AudioEngine? _engine;
  final _subs = <StreamSubscription<Object?>>[];
  bool _disposed = false;
  int _loadId = 0;

  String? current;
  bool playing = false;
  bool loading = false;
  bool failed = false;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  int speed = 0;

  List<PlaylistItem> get _ready => [
        for (final item in _items())
          if (item.audio.state == AudioState.ready && item.audio.url != null)
            item
      ];

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  AudioEngine _open() {
    final open = _engine;
    if (open != null) return open;
    final engine = _engine = ArticleAudioPlayer.engineFactory();
    _subs
      ..add(engine.position.listen((p) {
        if (loading) return;
        position = p;
        _changed();
      }))
      ..add(engine.playing.listen((p) {
        playing = p;
        _changed();
      }))
      ..add(engine.completed.listen((done) {
        if (done && !loading) unawaited(_finished());
      }));
    return engine;
  }

  Future<void> _finished() async {
    if (_neighbor(1) case final next?) return play(next);
    await _engine?.pause();
    await _engine?.seek(Duration.zero);
  }

  /// Item pronto antes (-1) ou depois (1) do atual.
  PlaylistItem? _neighbor(int step) {
    final ready = _ready;
    final at = ready.indexWhere((item) => item.articleId == current);
    if (at < 0) return null;
    return ready.elementAtOrNull(at + step < 0 ? ready.length : at + step);
  }

  bool get hasNext => _neighbor(1) != null;
  bool get hasPrevious => _neighbor(-1) != null;

  Future<void> next() async {
    if (_neighbor(1) case final item?) await play(item);
  }

  Future<void> previous() async {
    if (_neighbor(-1) case final item?) await play(item);
  }

  Future<void> playAll() async {
    if (_ready.firstOrNull case final first?) await play(first);
  }

  Future<void> play(PlaylistItem item) async {
    if (item.articleId == current && !failed) return toggle();
    final id = ++_loadId;
    current = item.articleId;
    loading = true;
    failed = false;
    position = Duration.zero;
    duration = Duration(seconds: item.audio.durationSeconds ?? 0);
    _changed();
    try {
      final engine = _open();
      await engine.pause();
      final loaded = await engine.load(item.audio.url!);
      if (_disposed || id != _loadId) return;
      duration = loaded ?? duration;
      loading = false;
      await engine.setSpeed(speeds[speed]);
      await AudioFocus.play(engine);
      Analytics.log('playlist_audio_played', {'id': item.articleId});
    } on Object catch (e) {
      // Trocou de áudio no meio do carregamento: o erro é do anterior.
      if (_disposed || id != _loadId) return;
      debugPrint('[playlist] falha ao carregar: $e');
      loading = false;
      failed = true;
    }
    _changed();
  }

  Future<void> toggle() async {
    final engine = _engine;
    if (engine == null || loading) return;
    playing ? await engine.pause() : await AudioFocus.play(engine);
  }

  Future<void> seek(Duration to) async => _engine?.seek(to);

  Future<void> nextSpeed() async {
    speed = (speed + 1) % speeds.length;
    _changed();
    await _engine?.setSpeed(speeds[speed]);
  }

  /// Para de vez (o áudio saiu da playlist).
  void stop() {
    _loadId++;
    current = null;
    loading = false;
    failed = false;
    playing = false;
    unawaited(_engine?.pause());
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final sub in _subs) {
      sub.cancel();
    }
    AudioFocus.release(_engine);
    _engine?.dispose();
    super.dispose();
  }
}

/// Playlist da aba Salvos: o que está tocando e as áudio-notícias guardadas.
class AudioPlaylistView extends StatefulWidget {
  const AudioPlaylistView(
      {super.key,
      required this.player,
      this.pollEvery = const Duration(seconds: 5)});
  final PlaylistPlayer player;
  final Duration pollEvery;

  @override
  State<AudioPlaylistView> createState() => _AudioPlaylistViewState();
}

class _AudioPlaylistViewState extends State<AudioPlaylistView> {
  Timer? _poll;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
    // Enquanto alguma matéria está sendo narrada, acompanha até ficar pronta.
    _poll = Timer.periodic(widget.pollEvery, (_) {
      if (AppScope.read(context)
          .playlist
          .any((item) => item.audio.state == AudioState.generating)) {
        _refresh();
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_asking || !mounted) return;
    _asking = true;
    await AppScope.read(context).refreshPlaylist();
    _asking = false;
  }

  void _remove(AppState state, String id) {
    if (widget.player.current == id) widget.player.stop();
    state.removeFromPlaylist(id);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final items = state.playlist;
    if (items.isEmpty) {
      return const EmptyState(
        icon: Icons.playlist_play,
        title: 'Monte sua playlist de notícias',
        message:
            'Abra uma matéria, toque em Ouvir e salve o áudio na playlist. Ele é narrado uma vez e fica guardado aqui.',
      );
    }
    return ListenableBuilder(
      listenable: widget.player,
      builder: (context, _) {
        final current = items
            .where((item) => item.articleId == widget.player.current)
            .firstOrNull;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (current != null)
              _NowPlaying(player: widget.player, id: current.articleId)
            else if (items.any((i) => i.audio.state == AudioState.ready))
              RButton('Tocar tudo', onPressed: widget.player.playAll),
            const SizedBox(height: 10),
            for (final (i, item) in items.indexed)
              _PlaylistRow(
                key: ValueKey('playlist-${item.articleId}'),
                item: item,
                active: item.articleId == current?.articleId,
                playing: widget.player.playing,
                showDivider: i < items.length - 1,
                onTap: () => switch (item.audio.state) {
                  AudioState.ready => widget.player.play(item),
                  AudioState.generating => null,
                  _ => state.addToPlaylist(item.articleId),
                },
                onRemove: () => _remove(state, item.articleId),
              ),
          ],
        );
      },
    );
  }
}

class _NowPlaying extends StatelessWidget {
  const _NowPlaying({required this.player, required this.id});
  final PlaylistPlayer player;
  final String id;

  @override
  Widget build(BuildContext context) {
    final article = Repo.instance.byId(id);
    final speed = PlaylistPlayer.speeds[player.speed]
        .toString()
        .replaceAll(RegExp(r'\.0$'), '')
        .replaceAll('.', ',');
    return RCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
              context
                  .tr(player.failed ? 'Não deu para tocar' : 'Tocando agora'),
              style: RText.footnote.withColor(RColors.textSecondary)),
          const SizedBox(height: 4),
          if (article != null)
            Pressable(
              pressedScale: 0.99,
              onTap: () => Routes.openArticle(id, source: 'feed'),
              child: NewsHeadline(article,
                  style: RText.headline,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis),
            ),
          const SizedBox(height: 14),
          AudioProgress(
              position: player.position,
              duration: player.duration,
              onSeek: player.seek),
          Row(
            children: [
              const SizedBox(width: 48),
              const Spacer(),
              IconButton(
                tooltip: context.tr('Áudio anterior'),
                icon: const Icon(Icons.skip_previous),
                color: RColors.textPrimary,
                onPressed: player.hasPrevious ? player.previous : null,
              ),
              const SizedBox(width: 6),
              Pressable(
                onTap: player.failed
                    ? () {
                        final item = AppScope.read(context)
                            .playlist
                            .where((item) => item.articleId == id)
                            .firstOrNull;
                        if (item != null) player.play(item);
                      }
                    : player.toggle,
                semanticLabel: context.tr(player.playing ? 'Pausar' : 'Ouvir'),
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: const BoxDecoration(
                      color: RColors.radar, shape: BoxShape.circle),
                  child: player.loading
                      ? const Padding(
                          padding: EdgeInsets.all(15),
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: RColors.onRadar),
                        )
                      : Icon(
                          player.failed
                              ? Icons.refresh
                              : player.playing
                                  ? Icons.pause
                                  : Icons.play_arrow,
                          color: RColors.onRadar,
                          size: 28),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: context.tr('Próximo áudio'),
                icon: const Icon(Icons.skip_next),
                color: RColors.textPrimary,
                onPressed: player.hasNext ? player.next : null,
              ),
              const Spacer(),
              SizedBox(
                width: 48,
                child: TextButton(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  onPressed: player.nextSpeed,
                  child: Text('${speed}x', style: RText.footnoteEmph),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PlaylistRow extends StatelessWidget {
  const _PlaylistRow(
      {super.key,
      required this.item,
      required this.active,
      required this.playing,
      required this.showDivider,
      required this.onTap,
      required this.onRemove});
  final PlaylistItem item;
  final bool active;
  final bool playing;
  final bool showDivider;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final article = Repo.instance.byId(item.articleId);
    if (article == null) return const SizedBox.shrink();
    final status = switch (item.audio.state) {
      AudioState.ready =>
        audioClock(Duration(seconds: item.audio.durationSeconds ?? 0)),
      AudioState.generating => context.tr('Narrando… fica pronto em instantes'),
      AudioState.noText =>
        context.tr('Sem o texto completo. Abra a matéria e toque em Ouvir.'),
      AudioState.unavailable =>
        context.tr('Áudio indisponível para esta matéria.'),
      _ => context.tr('A narração falhou. Toque para tentar de novo.'),
    };
    return Container(
      decoration: BoxDecoration(
        border: showDivider
            ? const Border(
                bottom: BorderSide(color: RColors.separator, width: 0.5))
            : null,
      ),
      child: Row(
        children: [
          Expanded(
            child: MergeSemantics(
              child: Pressable(
                pressedScale: 0.99,
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      Thumbnail(
                          category: article.category,
                          imageUrls: article.imageUrls,
                          width: 56,
                          height: 56),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            NewsHeadline(article,
                                style: active
                                    ? RText.subheadlineEmph
                                        .withColor(RColors.radar)
                                    : RText.subheadlineEmph,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                if (item.audio.state ==
                                    AudioState.generating) ...[
                                  const SizedBox(
                                    width: 12,
                                    height: 12,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2, color: RColors.radar),
                                  ),
                                  const SizedBox(width: 8),
                                ] else if (item.audio.state ==
                                    AudioState.ready) ...[
                                  Icon(
                                      active && playing
                                          ? Icons.graphic_eq
                                          : Icons.play_arrow,
                                      size: 16,
                                      color: active
                                          ? RColors.radar
                                          : RColors.textSecondary),
                                  const SizedBox(width: 4),
                                ],
                                Flexible(
                                  child: Text(status,
                                      style: RText.footnote
                                          .withColor(RColors.textSecondary)),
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
            ),
          ),
          IconButton(
            tooltip: context.tr('Remover da playlist'),
            icon:
                const Icon(Icons.close, size: 20, color: RColors.textSecondary),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}
