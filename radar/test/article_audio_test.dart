import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/data/mock_data.dart';
import 'package:radar/data/mock_repository.dart';
import 'package:radar/data/models.dart';
import 'package:radar/data/repository.dart';
import 'package:radar/widgets/article_audio_player.dart';

class _AudioRepository extends MockRepository {
  _AudioRepository(this.answers) : super(latency: false);
  final List<ArticleAudio> answers;
  final calls = <bool>[];
  final texts = <String?>[];

  @override
  Future<ArticleAudio> articleAudio(String articleId,
      {bool request = false, String? fullText}) async {
    calls.add(request);
    texts.add(fullText);
    return answers.length > 1 ? answers.removeAt(0) : answers.single;
  }
}

class _FakeEngine implements AudioEngine {
  String? url;
  final played = <bool>[];
  final _position = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  bool disposed = false;

  @override
  Stream<Duration> get position => _position.stream;
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<bool> get completed => const Stream.empty();
  @override
  Duration? get duration => const Duration(minutes: 2, seconds: 5);
  @override
  Future<Duration?> load(String url) async {
    this.url = url;
    return duration;
  }

  @override
  Future<void> play() async {
    played.add(true);
    _playing.add(true);
  }

  @override
  Future<void> pause() async {
    played.add(false);
    _playing.add(false);
  }

  @override
  Future<void> seek(Duration to) async => _position.add(to);
  @override
  Future<void> setSpeed(double speed) async {}
  @override
  Future<void> dispose() async => disposed = true;
}

void main() {
  final article = buildMockArticles().first;
  late _FakeEngine engine;
  late RadarRepository previous;

  setUp(() {
    previous = Repo.instance;
    engine = _FakeEngine();
    ArticleAudioPlayer.engineFactory = () => engine;
  });
  tearDown(() {
    Repo.instance = previous;
    ArticleAudioPlayer.engineFactory = JustAudioEngine.new;
  });

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(MaterialApp(
        locale: const Locale('pt', 'BR'),
        supportedLocales: const [Locale('pt', 'BR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: ArticleAudioPlayer(
            article: article,
            fullText: () => const ['Primeiro parágrafo.', 'Segundo parágrafo.'],
            pollEvery: const Duration(seconds: 1),
          ),
        ),
      ));

  testWidgets('asks for the narration, waits while AI generates it and plays',
      (tester) async {
    final repo = _AudioRepository([
      const ArticleAudio(AudioState.generating),
      const ArticleAudio(AudioState.generating),
      const ArticleAudio(AudioState.ready,
          url: 'https://appnewsai.discloud.app/m/x/audio.wav?v=1',
          durationSeconds: 125),
    ]);
    Repo.instance = repo;
    await pump(tester);
    await tester.pump();
    expect(find.textContaining('A IA está narrando'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    // Só o primeiro pedido dispara a geração; depois o app só consulta.
    expect(repo.calls, [true, false, false]);
    // A matéria inteira vai junto no pedido; as consultas não reenviam o texto.
    expect(
        repo.texts, ['Primeiro parágrafo.\n\nSegundo parágrafo.', null, null]);
    expect(engine.url, 'https://appnewsai.discloud.app/m/x/audio.wav?v=1');
    expect(engine.played, [true]);
    expect(find.text('2:05'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.pause));
    await tester.pump();
    expect(engine.played, [true, false]);
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);

    await tester.tap(find.text('1x'));
    await tester.pump();
    expect(find.text('1,25x'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    expect(engine.disposed, isTrue);
  });

  testWidgets('without AI configured it says the audio is unavailable',
      (tester) async {
    Repo.instance =
        _AudioRepository([const ArticleAudio(AudioState.unavailable)]);
    await pump(tester);
    await tester.pump();
    expect(find.text('Áudio indisponível para esta matéria.'), findsOneWidget);
    expect(engine.url, isNull);
  });

  testWidgets(
      'without the full text it says so instead of narrating the synopsis',
      (tester) async {
    Repo.instance = _AudioRepository([const ArticleAudio(AudioState.noText)]);
    await pump(tester);
    await tester.pump();
    expect(
        find.text(
            'Não encontramos o texto completo desta matéria para narrar.'),
        findsOneWidget);
    expect(find.text('Tentar de novo'), findsOneWidget);
    expect(engine.url, isNull);
  });

  testWidgets('a failed generation can be retried', (tester) async {
    final repo = _AudioRepository([
      const ArticleAudio(AudioState.failed),
      const ArticleAudio(AudioState.ready, url: 'https://a/audio.wav'),
    ]);
    Repo.instance = repo;
    await pump(tester);
    await tester.pump();
    await tester.tap(find.text('Tentar de novo'));
    await tester.pump();
    await tester.pump();
    expect(repo.calls, [true, true]);
    expect(engine.url, 'https://a/audio.wav');
  });

  test('reads the status sent by the backend', () {
    final audio = ArticleAudio.fromJson({
      'status': 'ready',
      'url': '/m/x/audio.wav?v=abc',
      'durationSeconds': 90,
    });
    expect(audio.state, AudioState.ready);
    expect(audio.url, '/m/x/audio.wav?v=abc');
    expect(audio.durationSeconds, 90);
    expect(
        ArticleAudio.fromJson({'status': 'no_text'}).state, AudioState.noText);
    expect(ArticleAudio.fromJson({'status': 'novo'}).state,
        AudioState.unavailable);
  });
}
