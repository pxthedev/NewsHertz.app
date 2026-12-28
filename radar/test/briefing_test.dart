import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/data/mock_repository.dart';
import 'package:radar/data/models.dart';
import 'package:radar/data/repository.dart';
import 'package:radar/screens/briefing_screen.dart';
import 'package:radar/state/app_state.dart';
import 'package:radar/widgets/article_audio_player.dart';

Briefing _briefing(String status, {String plan = 'free'}) => Briefing.fromJson({
      'status': status,
      'day': '2026-12-27',
      'plan': plan,
      'stories': 2,
      if (status == 'ready') ...{
        'url': 'https://a/b.wav',
        'durationSeconds': 80,
        'chapters': [
          {
            'articleId': 'um',
            'title': 'Primeira notícia',
            'category': 'ia',
            'startSeconds': 4.5
          },
          {
            'articleId': 'dois',
            'title': 'Segunda notícia',
            'category': 'chips',
            'startSeconds': 40
          },
        ],
      },
    });

class _Repo extends MockRepository {
  _Repo(this.answers) : super(latency: false);

  /// Uma resposta por chamada; a última se repete.
  final List<Object> answers;
  final requests = <bool>[];

  @override
  Future<Briefing> briefing({bool request = false}) async {
    requests.add(request);
    final answer = answers.length > 1 ? answers.removeAt(0) : answers.first;
    return answer is Briefing ? answer : throw answer;
  }
}

class _Engine implements AudioEngine {
  final seeks = <Duration>[];
  String? url;
  bool broken = false;
  bool disposed = false;
  final _position = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();

  @override
  Stream<Duration> get position => _position.stream;
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<bool> get completed => const Stream.empty();
  @override
  Duration? get duration => const Duration(seconds: 80);
  @override
  Future<Duration?> load(String to) async {
    if (broken) throw Exception('sem áudio');
    url = to;
    return duration;
  }

  @override
  Future<void> play() async => _playing.add(true);
  @override
  Future<void> pause() async => _playing.add(false);
  @override
  Future<void> seek(Duration to) async {
    seeks.add(to);
    _position.add(to);
  }

  @override
  Future<void> setSpeed(double speed) async {}
  @override
  Future<void> dispose() async => disposed = true;
}

void main() {
  late _Engine engine;
  late RadarRepository previous;
  setUp(() {
    previous = Repo.instance;
    engine = _Engine();
    ArticleAudioPlayer.engineFactory = () => engine;
  });
  tearDown(() {
    Repo.instance = previous;
    ArticleAudioPlayer.engineFactory = JustAudioEngine.new;
  });

  Future<(_Repo, AppState)> open(WidgetTester tester, List<Object> answers,
      {bool pro = false}) async {
    final repo = _Repo(answers);
    Repo.instance = repo;
    final state = AppState(repo: repo)
      ..setAiConsent(true)
      ..isPro = pro;
    await tester.pumpWidget(AppScope(
      state: state,
      child: const MaterialApp(
        locale: Locale('pt', 'BR'),
        supportedLocales: [Locale('pt', 'BR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: BriefingScreen(),
      ),
    ));
    await tester.pump();
    return (repo, state);
  }

  Future<void> close(WidgetTester tester, AppState state) async {
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  }

  testWidgets('abrir não narra; tocar em ouvir pede e espera ficar pronto',
      (tester) async {
    final (repo, state) = await open(tester,
        [_briefing('none'), _briefing('generating'), _briefing('ready')]);
    expect(repo.requests, [false]);
    await tester.tap(find.text('Ouvir o briefing de hoje'));
    await tester.pump();
    expect(repo.requests, [false, true]);
    expect(find.textContaining('narrando'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(repo.requests, [false, true, false]);
    expect(find.text('Primeira notícia'), findsOneWidget);
    expect(find.text('Briefing completo no Pro'), findsOneWidget);
    await close(tester, state);
  });

  testWidgets('tocar numa notícia começa dela e conta como ouvido',
      (tester) async {
    final (repo, state) = await open(tester, [_briefing('ready')]);
    await tester.tap(find.text('Segunda notícia'));
    await tester.pump();
    await tester.pump();
    expect(engine.url, 'https://a/b.wav');
    expect(engine.seeks, [const Duration(seconds: 40)]);
    expect(repo.requests, [false, true]);
    expect(find.byIcon(Icons.pause), findsOneWidget);

    await tester.tap(find.text('Primeira notícia'));
    await tester.pump();
    expect(engine.seeks.last, const Duration(milliseconds: 4500));
    expect(repo.requests, hasLength(2));
    await close(tester, state);
    expect(engine.disposed, isTrue);
  });

  testWidgets('áudio que não carrega dá para tentar de novo', (tester) async {
    engine.broken = true;
    final (_, state) = await open(tester, [_briefing('ready')]);
    await tester.tap(find.byIcon(Icons.play_arrow));
    await tester.pump();
    await tester.pump();
    expect(find.text('Não deu para tocar'), findsOneWidget);
    engine.broken = false;
    await tester.tap(find.byIcon(Icons.play_arrow));
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.pause), findsOneWidget);
    await close(tester, state);
  });

  testWidgets('quem assinou depois monta a versão completa', (tester) async {
    final (repo, state) = await open(
        tester, [_briefing('ready'), _briefing('ready', plan: 'pro')],
        pro: true);
    expect(find.text('Briefing completo no Pro'), findsNothing);
    await tester.scrollUntilVisible(
        find.text('Montar a versão completa'), 200);
    await tester.tap(find.text('Montar a versão completa'));
    await tester.pump();
    await tester.pump();
    expect(repo.requests, [false, true]);
    expect(find.text('Montar a versão completa'), findsNothing);
    await close(tester, state);
  });

  testWidgets('sem conexão, sem notícia e sem servidor de voz',
      (tester) async {
    var (repo, state) = await open(
        tester, [const RepoException('Sem conexão.'), _briefing('empty')]);
    expect(find.text('Sem conexão.'), findsOneWidget);
    await tester.tap(find.text('Tentar de novo'));
    await tester.pump();
    expect(find.text('Nada novo nos seus tópicos'), findsOneWidget);
    expect(repo.requests, [false, false]);
    await close(tester, state);

    (repo, state) = await open(tester, [_briefing('unavailable')]);
    expect(find.text('Briefing indisponível agora'), findsOneWidget);
    expect(find.text('Briefing completo no Pro'), findsNothing);
    await close(tester, state);
  });
}
