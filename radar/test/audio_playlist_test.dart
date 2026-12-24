import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/data/mock_data.dart';
import 'package:radar/data/mock_repository.dart';
import 'package:radar/data/models.dart';
import 'package:radar/data/repository.dart';
import 'package:radar/screens/saved_screen.dart';
import 'package:radar/state/app_state.dart';
import 'package:radar/widgets/article_audio_player.dart';
import 'package:radar/widgets/audio_playlist.dart';

ArticleAudio _ready(String id) => ArticleAudio(AudioState.ready,
    url: 'https://a/$id.wav', durationSeconds: 65);

class _PlaylistRepository extends MockRepository {
  _PlaylistRepository(List<Article> articles) : super(latency: false) {
    remember(articles);
  }
  List<PlaylistItem> items = [];
  final added = <String>[];
  final removed = <String>[];
  Object? refuse;

  @override
  Future<List<PlaylistItem>> audioPlaylist() async => items;

  @override
  Future<ArticleAudio> addToPlaylist(String articleId,
      {String? fullText}) async {
    if (refuse case final error?) throw error;
    added.add(articleId);
    const audio = ArticleAudio(AudioState.generating);
    items = [
      PlaylistItem(articleId, audio),
      ...items.where((i) => i.articleId != articleId)
    ];
    return audio;
  }

  @override
  Future<void> removeFromPlaylist(String articleId) async {
    removed.add(articleId);
    items = items.where((i) => i.articleId != articleId).toList();
  }
}

class _FakeEngine implements AudioEngine {
  final loaded = <String>[];
  int pauses = 0;
  bool isPlaying = false;
  bool disposed = false;
  final _position = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final done = StreamController<bool>.broadcast();

  @override
  Stream<Duration> get position => _position.stream;
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<bool> get completed => done.stream;
  @override
  Duration? get duration => const Duration(seconds: 65);
  @override
  Future<Duration?> load(String url) async {
    loaded.add(url);
    return duration;
  }

  @override
  Future<void> play() async => _playing.add(isPlaying = true);
  @override
  Future<void> pause() async {
    pauses++;
    _playing.add(isPlaying = false);
  }

  @override
  Future<void> seek(Duration to) async => _position.add(to);
  @override
  Future<void> setSpeed(double speed) async {}
  @override
  Future<void> dispose() async => disposed = true;
}

void main() {
  final articles = buildMockArticles().take(3).toList();
  final [a, b, c] = articles;
  late _PlaylistRepository repo;
  late _FakeEngine engine;
  late RadarRepository previous;
  late AppState state;

  setUp(() {
    previous = Repo.instance;
    Repo.instance = repo = _PlaylistRepository(articles);
    engine = _FakeEngine();
    ArticleAudioPlayer.engineFactory = () => engine;
    state = AppState(repo: repo)..setAiConsent(true);
  });
  tearDown(() {
    Repo.instance = previous;
    ArticleAudioPlayer.engineFactory = JustAudioEngine.new;
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(AppScope(
      state: state,
      child: const MaterialApp(
        locale: Locale('pt', 'BR'),
        supportedLocales: [Locale('pt', 'BR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: SavedScreen()),
      ),
    ));
    await tester.tap(find.text('Playlist'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  }

  testWidgets('an empty playlist explains how to fill it', (tester) async {
    await open(tester);
    expect(find.text('Monte sua playlist de notícias'), findsOneWidget);
    await close(tester);
  });

  testWidgets('plays the saved audios in sequence without narrating again',
      (tester) async {
    repo.items = [
      PlaylistItem(a.id, _ready(a.id)),
      PlaylistItem(b.id, const ArticleAudio(AudioState.generating)),
      PlaylistItem(c.id, _ready(c.id)),
    ];
    await open(tester);
    expect(find.text('1:05'), findsNWidgets(2));
    expect(find.textContaining('Narrando'), findsOneWidget);

    await tester.tap(find.text('Tocar tudo'));
    await tester.pump();
    await tester.pump();
    expect(engine.loaded, ['https://a/${a.id}.wav']);
    expect(engine.isPlaying, isTrue);
    expect(find.text('Tocando agora'), findsOneWidget);

    // Acabou o primeiro: pula o que ainda está sendo narrado.
    engine.done.add(true);
    await tester.pump();
    await tester.pump();
    expect(engine.loaded, ['https://a/${a.id}.wav', 'https://a/${c.id}.wav']);

    // Acabou o último: para no começo dele.
    engine.done.add(true);
    await tester.pump();
    await tester.pump();
    expect(engine.loaded, hasLength(2));
    expect(engine.isPlaying, isFalse);
    expect(repo.added, isEmpty);

    await close(tester);
    expect(engine.disposed, isTrue);
  });

  testWidgets('follows the narration until it is ready', (tester) async {
    repo.items = [
      PlaylistItem(a.id, const ArticleAudio(AudioState.generating))
    ];
    await open(tester);
    expect(find.textContaining('Narrando'), findsOneWidget);
    repo.items = [PlaylistItem(a.id, _ready(a.id))];
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.textContaining('Narrando'), findsNothing);
    expect(find.text('1:05'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a failed narration is asked again with a tap', (tester) async {
    repo.items = [PlaylistItem(a.id, const ArticleAudio(AudioState.failed))];
    await open(tester);
    await tester.tap(find.textContaining('A narração falhou'));
    await tester.pump();
    await tester.pump();
    expect(repo.added, [a.id]);
    expect(find.textContaining('Narrando'), findsOneWidget);
    await close(tester);
  });

  testWidgets('removing can be undone before it reaches the server',
      (tester) async {
    repo.items = [PlaylistItem(a.id, _ready(a.id))];
    await open(tester);
    await tester.tap(find.byTooltip('Remover da playlist'));
    await tester.pump();
    expect(state.inPlaylist(a.id), isFalse);
    // Uma consulta no meio não traz de volta o que foi removido.
    await state.refreshPlaylist();
    expect(state.inPlaylist(a.id), isFalse);
    state.toast.value!.onAction!();
    await tester.pump();
    expect(state.inPlaylist(a.id), isTrue);
    await tester.pump(const Duration(seconds: 7));
    expect(repo.removed, isEmpty);

    await tester.tap(find.byTooltip('Remover da playlist'));
    await tester.pump(const Duration(seconds: 7));
    expect(repo.removed, [a.id]);
    await close(tester);
  });

  testWidgets('a saved story goes to the playlist from its row',
      (tester) async {
    state.savedIds.add(a.id);
    await open(tester);
    await tester.tap(find.text('Ler depois'));
    await tester.pump();
    await tester.tap(find.byTooltip('Salvar na playlist'));
    await tester.pump();
    await tester.pump();
    expect(repo.added, [a.id]);
    expect(find.byTooltip('Remover da playlist'), findsOneWidget);
    await close(tester);
  });

  testWidgets('shows the reason when the server refuses', (tester) async {
    repo.refuse = const RepoException('Você usou as 3 áudio-notícias grátis.',
        statusCode: 429);
    await state.addToPlaylist(a.id);
    expect(state.inPlaylist(a.id), isFalse);
    expect(state.toast.value!.message, 'Você usou as 3 áudio-notícias grátis.');
    await tester.pump(const Duration(seconds: 10));
    state.dispose();
  });

  testWidgets('only one audio plays at a time', (tester) async {
    final other = _FakeEngine();
    await AudioFocus.play(other);
    final player = PlaylistPlayer(() => [PlaylistItem(a.id, _ready(a.id))]);
    await player.playAll();
    expect(other.isPlaying, isFalse);
    expect(engine.isPlaying, isTrue);
    player.dispose();
  });

  test('reads the playlist sent by the backend', () {
    final item = PlaylistItem.fromJson({
      'articleId': 'x',
      'addedAt': '2026-12-23T12:00:00Z',
      'audio': {
        'status': 'ready',
        'url': '/m/x/audio.wav?v=1',
        'durationSeconds': 90
      },
    });
    expect(item.articleId, 'x');
    expect(item.audio.state, AudioState.ready);
  });
}
