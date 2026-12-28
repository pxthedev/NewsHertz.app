import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/data/api/api_client.dart';
import 'package:radar/data/api/http_repository.dart';
import 'package:radar/data/credential_vault.dart';
import 'package:radar/data/local_store.dart';
import 'package:radar/data/mock_data.dart';
import 'package:radar/data/models.dart';
import 'package:radar/data/repository.dart';
import 'package:radar/screens/home_screen.dart';
import 'package:radar/screens/root_shell.dart';
import 'package:radar/state/app_state.dart';
import 'package:radar/widgets/news.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _offlineText = 'Sem conexão. Mostrando as últimas notícias salvas.';
const _slowText =
    'O NewsHertz está demorando para responder. Mostrando as últimas notícias salvas.';
const _trending = {
  'tag': 'chips',
  'count': 3,
  'perDay': [0, 0, 0, 0, 1, 1, 1]
};

/// Abertura do app: notícias salvas na hora, nova tentativa sozinha e aviso
/// que diz a verdade sobre a conexão.
void main() {
  late LocalStore store;
  late AppState state;
  late HttpRepository repo;
  late List<String> calls;
  late Future<http.Response> Function(http.Request) network;

  http.Response json(Object body, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(body)), status,
      headers: {'content-type': 'application/json'});

  Article article(String id) => buildMockArticles().first.copyWith(
      id: id, publishedAt: DateTime.now().subtract(const Duration(minutes: 5)));

  Future<http.Response> online(http.Request r, List<Article> items) async =>
      switch (r.url.path) {
        '/v1/feed' => json({
            'items': [for (final a in items) a.toJson()]
          }),
        '/v1/feed/new-count' => json({'count': 0}),
        '/v1/home' => json({'scoopsSinceLastNight': 7, 'trending': _trending}),
        _ => json({}, 404),
      };

  Future<http.Response> noInternet(http.Request _) async =>
      throw http.ClientException('sem rede');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = await LocalStore.open(vault: MemoryCredentialVault());
    await store.setCredentials(
        token: 'conta', refreshToken: 'refresh', isAccount: true);
    calls = [];
    network = (r) => online(r, [article('nova')]);
    repo = HttpRepository(
        ApiClient(
            baseUrl: 'https://example.test',
            store: store,
            client: MockClient((r) {
              calls.add(r.url.path);
              return network(r);
            })),
        store);
    Repo.instance = repo;
    state = AppState(repo: repo, store: store, onboarded: true);
  });

  Future<void> save(List<Article> items) => repo.saveHomeSnapshot(
      HomeSnapshot(
          items: items,
          savedAt: DateTime.now().subtract(const Duration(hours: 1)),
          home: HomeSummary.fromJson(
              {'scoopsSinceLastNight': 3, 'trending': _trending})),
      topics: state.topics);

  Future<void> open(WidgetTester tester,
      {Widget screen = const Scaffold(body: HomeScreen())}) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // A fonte de teste é bem mais larga: ignora só avisos de overflow.
    final onError = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!d.toString().contains('overflowed')) onError?.call(d);
    };
    addTearDown(() => FlutterError.onError = onError);
    await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
            locale: const Locale('pt', 'BR'),
            supportedLocales: const [Locale('pt', 'BR')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: screen)));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    await tester.pump(const Duration(seconds: 60));
  }

  Finder row(String id) => find.byWidgetPredicate(
      (w) => w is NewsRow && w.article.id == id,
      skipOffstage: false);

  testWidgets('mostra as notícias salvas antes de a rede responder',
      (tester) async {
    await save([article('salva')]);
    final gate = Completer<void>();
    network = (r) async {
      await gate.future;
      return online(r, [article('nova')]);
    };
    await open(tester);
    expect(row('salva'), findsOneWidget);
    expect(find.text('Atualizando…'), findsOneWidget);
    expect(find.text(_offlineText), findsNothing);

    gate.complete();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(row('nova'), findsOneWidget);
    expect(row('salva'), findsNothing);
    expect(find.text('7 furos desde ontem à noite'), findsOneWidget);
    final kept = repo.homeSnapshot(topics: state.topics)!;
    expect(kept.items.single.id, 'nova');
    expect(kept.home!.scoopsSinceLastNight, 7);
    await close(tester);
  });

  testWidgets('queda rápida não vira aviso e se resolve sozinha',
      (tester) async {
    await save([article('salva')]);
    network = noInternet;
    await open(tester);
    await tester.pump(const Duration(milliseconds: 500));
    network = (r) => online(r, [article('nova')]);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text(_offlineText), findsNothing);
    }
    expect(row('nova'), findsOneWidget);
    await close(tester);
  });

  testWidgets('sem internet avisa, guarda a tela e volta sem recarregar',
      (tester) async {
    await save([article('salva')]);
    network = noInternet;
    await open(tester);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text(_offlineText), findsOneWidget);
    expect(row('salva'), findsOneWidget);

    network = (r) => online(r, [article('nova')]);
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text(_offlineText), findsNothing);
    expect(row('nova'), findsOneWidget);
    expect(calls, contains('/v1/me'), reason: 'perfil também é refeito');
    await close(tester);
  });

  testWidgets('servidor lento não é chamado de falta de conexão',
      (tester) async {
    await save([article('salva')]);
    network = (_) => Completer<http.Response>().future;
    await open(tester);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text(_slowText), findsOneWidget);
    expect(find.text(_offlineText), findsNothing);
    expect(row('salva'), findsOneWidget);
    await close(tester);
  });

  testWidgets('sem nada salvo mostra o erro e carrega quando a rede volta',
      (tester) async {
    network = noInternet;
    await open(tester);
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('Sem conexão. Tentando de novo…', skipOffstage: false),
        findsOneWidget);
    network = (r) => online(r, [article('nova')]);
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(row('nova'), findsOneWidget);
    await close(tester);
  });

  testWidgets('quem já rolou a lista não perde o lugar', (tester) async {
    await save([for (var i = 0; i < 20; i++) article('salva-$i')]);
    final gate = Completer<void>();
    network = (r) async {
      await gate.future;
      return online(r, [article('nova'), article('salva-0')]);
    };
    await open(tester);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await tester.pump(const Duration(seconds: 1));
    final position =
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    final before = position.pixels;
    expect(before, greaterThan(300));

    gate.complete();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 400));
    expect(position.pixels, before);
    expect(row('nova'), findsNothing);
    expect(find.text('1 novas'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a abertura pede cada coisa uma vez só', (tester) async {
    await open(tester, screen: const RootShell());
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    for (final path in ['/v1/feed', '/v1/home', '/v1/explore']) {
      expect(calls.where((c) => c == path), hasLength(1), reason: path);
    }
    await close(tester);
  });

  test('o que foi guardado só vale para os mesmos filtros e some ao sair',
      () async {
    await save([article('salva')]);
    expect(repo.homeSnapshot(topics: state.topics), isNotNull);
    expect(
        repo.homeSnapshot(topics: state.topics, showRumors: true), isNull);
    expect(repo.homeSnapshot(), isNull);
    await store.clearUserData();
    expect(repo.homeSnapshot(topics: state.topics), isNull);
    state.dispose();
  });

  test('repete leitura com servidor reiniciando, mas nunca uma escrita',
      () async {
    final api = ApiClient(
        baseUrl: 'https://example.test',
        store: store,
        retryDelays: const [Duration.zero, Duration.zero],
        client: MockClient((r) async {
          calls.add(r.method);
          return calls.length < 3 ? json({}, 502) : json({'ok': true});
        }));
    expect(await api.get('/v1/home'), {'ok': true});
    expect(calls, ['GET', 'GET', 'GET']);

    calls.clear();
    await expectLater(
        api.post('/v1/community/posts'), throwsA(isA<RepoException>()));
    expect(calls, ['POST']);
    state.dispose();
  });
}
