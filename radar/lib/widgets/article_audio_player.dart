import 'dart:async';

import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../services/analytics.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/primitives.dart';

/// O que o player precisa de um motor de áudio (just_audio no app, falso nos testes).
abstract class AudioEngine {
  Stream<Duration> get position;
  Stream<bool> get playing;
  Stream<bool> get completed;
  Duration? get duration;
  Future<Duration?> load(String url);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration to);
  Future<void> setSpeed(double speed);
  Future<void> dispose();
}

class JustAudioEngine implements AudioEngine {
  final _player = AudioPlayer();

  @override
  Stream<Duration> get position => _player.positionStream;
  @override
  Stream<bool> get playing => _player.playingStream;
  @override
  Stream<bool> get completed => _player.processingStateStream
      .map((state) => state == ProcessingState.completed);
  @override
  Duration? get duration => _player.duration;
  @override
  Future<Duration?> load(String url) => _player.setUrl(url);
  @override
  Future<void> play() async {
    // play() só termina quando o áudio para: não dá para esperar por ele.
    unawaited(_player.play());
  }

  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> seek(Duration to) => _player.seek(to);
  @override
  Future<void> setSpeed(double speed) => _player.setSpeed(speed);
  @override
  Future<void> dispose() => _player.dispose();
}

/// Um áudio por vez: quem começa a tocar pausa o que estava tocando.
abstract final class AudioFocus {
  static AudioEngine? _current;

  static Future<void> play(AudioEngine engine) async {
    final previous = _current;
    _current = engine;
    if (previous != null && !identical(previous, engine)) {
      await previous.pause();
    }
    await engine.play();
  }

  static void release(AudioEngine? engine) {
    if (identical(_current, engine)) _current = null;
  }
}

/// Áudio-notícia: pede a narração da matéria (gerada por IA no backend),
/// espera ficar pronta e toca com play/pause, barra de progresso e velocidade.
class ArticleAudioPlayer extends StatefulWidget {
  const ArticleAudioPlayer({
    super.key,
    required this.article,
    this.onClose,
    this.fullText,
    this.pollEvery = const Duration(seconds: 4),
    this.maxPolls = 150,
  });

  final Article article;
  final VoidCallback? onClose;

  /// Parágrafos da matéria inteira que o app já tem (corpo ou o texto lido no
  /// site do veículo). Vão junto no pedido: a narração é da matéria toda.
  final List<String> Function()? fullText;
  final Duration pollEvery;
  final int maxPolls;

  /// Trocado nos testes por um motor falso.
  static AudioEngine Function() engineFactory = JustAudioEngine.new;

  @override
  State<ArticleAudioPlayer> createState() => _ArticleAudioPlayerState();
}

enum _Phase { asking, generating, loading, ready, failed, noText, unavailable }

class _ArticleAudioPlayerState extends State<ArticleAudioPlayer> {
  static const _speeds = [1.0, 1.25, 1.5, 2.0];

  _Phase _phase = _Phase.asking;

  /// Motivo dado pelo servidor (cota do dia, por exemplo).
  String? _reason;
  AudioEngine? _engine;
  final _subs = <StreamSubscription<Object?>>[];
  Timer? _poll;
  int _polls = 0;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  int _speed = 0;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _ask(request: true);
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    AudioFocus.release(_engine);
    _engine?.dispose();
    super.dispose();
  }

  void _set(_Phase phase) {
    if (!_disposed) setState(() => _phase = phase);
  }

  Future<void> _ask({bool request = false}) async {
    ArticleAudio audio;
    try {
      audio = await Repo.instance.articleAudio(widget.article.id,
          request: request,
          fullText: request ? widget.fullText?.call().join('\n\n') : null);
    } on Object catch (e) {
      _reason = e is RepoException && e.statusCode == 429 ? e.message : null;
      if (request) return _set(_Phase.failed);
      return _schedule(); // falha momentânea no meio da espera: tenta de novo
    }
    if (_disposed) return;
    switch (audio.state) {
      case AudioState.ready when audio.url != null:
        await _load(audio);
      case AudioState.generating:
        _set(_Phase.generating);
        _schedule();
      case AudioState.none when !request:
        // O servidor reiniciou no meio da geração: pede de novo.
        await _ask(request: true);
      case AudioState.unavailable:
        _set(_Phase.unavailable);
      case AudioState.noText:
        _set(_Phase.noText);
      default:
        _set(_Phase.failed);
    }
  }

  void _schedule() {
    if (++_polls > widget.maxPolls) return _set(_Phase.failed);
    _poll = Timer(widget.pollEvery, () => _ask());
  }

  Future<void> _load(ArticleAudio audio) async {
    _set(_Phase.loading);
    final engine = ArticleAudioPlayer.engineFactory();
    _engine = engine;
    try {
      final loaded = await engine.load(audio.url!);
      if (_disposed) return;
      _duration = loaded ?? Duration(seconds: audio.durationSeconds ?? 0);
      _subs
        ..add(engine.position.listen((p) {
          if (!_disposed) setState(() => _position = p);
        }))
        ..add(engine.playing.listen((p) {
          if (!_disposed) setState(() => _playing = p);
        }))
        ..add(engine.completed.listen((done) async {
          if (!done || _disposed) return;
          await engine.pause();
          await engine.seek(Duration.zero);
        }));
      _set(_Phase.ready);
      await AudioFocus.play(engine);
      Analytics.log('article_audio_played', {'id': widget.article.id});
    } on Object catch (e) {
      debugPrint('[audio] falha ao carregar: $e');
      _set(_Phase.failed);
    }
  }

  Future<void> _retry() async {
    _polls = 0;
    _reason = null;
    _set(_Phase.asking);
    await _ask(request: true);
  }

  Future<void> _toggle() async {
    final engine = _engine;
    if (engine == null) return;
    _playing ? await engine.pause() : await AudioFocus.play(engine);
  }

  Future<void> _nextSpeed() async {
    setState(() => _speed = (_speed + 1) % _speeds.length);
    await _engine?.setSpeed(_speeds[_speed]);
  }

  Future<void> _skip(int seconds) async {
    final engine = _engine;
    if (engine == null) return;
    final to = _position + Duration(seconds: seconds);
    await engine.seek(
        to < Duration.zero ? Duration.zero : (to > _duration ? _duration : to));
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: BoxDecoration(
        color: RColors.bgCard,
        borderRadius: BorderRadius.circular(RRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.headphones, size: 18, color: RColors.radar),
              const SizedBox(width: 8),
              Expanded(
                child: Text(context.tr('Áudio-notícia'),
                    style: RText.footnoteEmph),
              ),
              if (_phase == _Phase.generating ||
                  _phase == _Phase.loading ||
                  _phase == _Phase.ready)
                _PlaylistButton(article: widget.article),
              if (widget.onClose != null)
                IconButton(
                  tooltip: context.tr('Fechar áudio'),
                  icon: const Icon(Icons.close,
                      size: 20, color: RColors.textSecondary),
                  onPressed: widget.onClose,
                ),
            ],
          ),
          const SizedBox(height: 6),
          switch (_phase) {
            _Phase.asking || _Phase.loading => _Waiting(
                text: context.tr('Preparando o áudio…'),
              ),
            _Phase.generating => _Waiting(
                text: context.tr(
                    'A IA está narrando a matéria inteira. Pode levar alguns minutos.'),
              ),
            _Phase.unavailable => Padding(
                padding: const EdgeInsets.only(bottom: 4, right: 8),
                child: Text(context.tr('Áudio indisponível para esta matéria.'),
                    style: RText.footnote.withColor(RColors.textSecondary)),
              ),
            _Phase.failed || _Phase.noText => Row(
                children: [
                  Expanded(
                    child: Text(
                        context.tr(_phase == _Phase.noText
                            ? 'Não encontramos o texto completo desta matéria para narrar.'
                            : _reason ?? 'Não deu para gerar o áudio.'),
                        style: RText.footnote.withColor(RColors.textSecondary)),
                  ),
                  TextButton(
                    onPressed: _retry,
                    child: Text(context.tr('Tentar de novo'),
                        style: RText.footnoteEmph.withColor(RColors.radar)),
                  ),
                ],
              ),
            _Phase.ready => _controls(context),
          },
        ],
      ),
    );
  }

  Widget _controls(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: context.tr('Voltar 10 segundos'),
              icon: const Icon(Icons.replay_10, color: RColors.textPrimary),
              onPressed: () => _skip(-10),
            ),
            Pressable(
              onTap: _toggle,
              semanticLabel: context.tr(_playing ? 'Pausar' : 'Ouvir'),
              child: Container(
                width: 48,
                height: 48,
                decoration: const BoxDecoration(
                    color: RColors.radar, shape: BoxShape.circle),
                child: Icon(_playing ? Icons.pause : Icons.play_arrow,
                    color: RColors.onRadar, size: 28),
              ),
            ),
            IconButton(
              tooltip: context.tr('Avançar 10 segundos'),
              icon: const Icon(Icons.forward_10, color: RColors.textPrimary),
              onPressed: () => _skip(10),
            ),
            const Spacer(),
            TextButton(
              onPressed: _nextSpeed,
              child: Text(
                  '${_speeds[_speed].toString().replaceAll(RegExp(r'\.0$'), '').replaceAll('.', ',')}x',
                  style: RText.footnoteEmph),
            ),
          ],
        ),
        AudioProgress(
          position: _position,
          duration: _duration,
          onSeek: (to) => _engine?.seek(to),
        ),
      ],
    );
  }
}

/// Tempo em minutos e segundos (2:05).
String audioClock(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// Barra de progresso do áudio, com o tempo tocado e o total.
class AudioProgress extends StatelessWidget {
  const AudioProgress(
      {super.key,
      required this.position,
      required this.duration,
      required this.onSeek});
  final Duration position;
  final Duration duration;
  final ValueChanged<Duration> onSeek;

  @override
  Widget build(BuildContext context) {
    final total = duration.inMilliseconds <= 0 ? 1 : duration.inMilliseconds;
    final at = position.inMilliseconds.clamp(0, total);
    final style = RText.caption1.withColor(RColors.textSecondary);
    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            activeTrackColor: RColors.radar,
            inactiveTrackColor: RColors.bgElevated,
            thumbColor: RColors.radar,
            overlayShape: SliderComponentShape.noOverlay,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
          ),
          child: Slider(
            value: at / total,
            onChanged: (v) =>
                onSeek(Duration(milliseconds: (v * total).round())),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 8, top: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(audioClock(position), style: style),
              Text(audioClock(duration), style: style),
            ],
          ),
        ),
      ],
    );
  }
}

/// Guarda (ou tira) o áudio da playlist da aba Salvos.
class _PlaylistButton extends StatelessWidget {
  const _PlaylistButton({required this.article});
  final Article article;

  @override
  Widget build(BuildContext context) {
    final state =
        context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier;
    if (state == null) return const SizedBox.shrink();
    final kept = state.inPlaylist(article.id);
    return IconButton(
      tooltip:
          context.tr(kept ? 'Remover da playlist' : 'Salvar na playlist'),
      icon: Icon(kept ? Icons.playlist_add_check : Icons.playlist_add,
          size: 22, color: kept ? RColors.radar : RColors.textPrimary),
      onPressed: () => kept
          ? state.removeFromPlaylist(article.id)
          : state.addToPlaylist(article.id),
    );
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4, right: 8),
        child: Row(
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                  strokeWidth: 2, color: RColors.radar),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(text,
                  style: RText.footnote.withColor(RColors.textSecondary)),
            ),
          ],
        ),
      );
}
