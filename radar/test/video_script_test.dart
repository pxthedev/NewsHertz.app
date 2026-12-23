import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/app.dart';
import 'package:radar/data/api/api_client.dart';
import 'package:radar/data/api/http_repository.dart';
import 'package:radar/data/credential_vault.dart';
import 'package:radar/data/local_store.dart';
import 'package:radar/data/repository.dart';
import 'package:radar/data/video_script.dart';
import 'package:radar/routes.dart';
import 'package:radar/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Roteiros de vídeo (Pro), abertos pelo Perfil.
void main() {
  Map<String, dynamic> article(int i) => {
        'id': 'materia-$i',
        'title': 'Notícia número $i',
        'summary': ['Resumo $i'],
        'body': 'Texto $i',
        'category': 'ia',
        'detectedAt': '2026-12-23T10:00:00Z',
        'publishedAt': '2026-12-23T10:00:00Z',
        'sources': <Object>[],
        'sourceCount': 1,
        'urgency': 'normal',
      };

  Map<String, dynamic> script() => {
        'format': 'long',
        'title': 'O chip que mudou tudo',
        'hook': 'Você viu isso?',
        'sections': [
          {
            'heading': 'O anúncio',
            'narration': 'A empresa mostrou o chip.',
            'visual': 'Foto do evento',
            'seconds': 12
          },
          {
            'heading': 'O impacto',
            'narration': 'Isso muda o mercado.',
            'visual': '',
            'seconds': 50
          },
        ],
        'callToAction': 'Siga para mais.',
        'caption': 'O chip do ano.',
        'hashtags': ['chip', 'tecnologia'],
        'durationSeconds': 68,
        'articles': [article(1)],
      };

  late List<Map<String, dynamic>> asked;
  late Future<http.Response> Function() answer;

  http.Response json(Object body, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), status,
          headers: {'content-type': 'application/json'});

  Future<AppState> make({bool pro = true, Duration? timeout}) async {
    SharedPreferences.setMockInitialValues({});
    asked = [];
    answer = () async => json(script());
    final store = await LocalStore.open(vault: MemoryCredentialVault());
    await store.setCredentials(
        token: 'account', refreshToken: 'refresh', isAccount: true);
    final api = ApiClient(
        baseUrl: 'https://example.test',
        store: store,
        timeout: timeout ?? const Duration(seconds: 15),
        client: MockClient((request) async {
          switch (request.url.path) {
            case '/v1/feed':
              return json({
                'items': [for (var i = 1; i <= 6; i++) article(i)]
              });
            case '/v1/search':
              return json({
                'articles': [article(9)],
                'people': <Object>[],
              });
            case '/v1/bip/script':
              asked.add(jsonDecode(request.body) as Map<String, dynamic>);
              return answer();
            case '/v1/me':
              return json({
                'id': 'conta-123',
                'name': 'Ana',
                'createdAt': '2026-12-01T10:00:00Z',
                'plan': {'id': 'free'},
              });
          }
          return json({}, 404);
        }));
    final repo = HttpRepository(api, store);
    Repo.instance = repo;
    return AppState(repo: repo, store: store, onboarded: true)
      ..isPro = pro
      ..aiConsentChoice = true;
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, AppState state,
      {Size size = const Size(390, 1600)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(RadarApp(state: state));
    unawaited(Routes.push(Routes.scripts));
    await settle(tester);
  }

  Future<void> close(WidgetTester tester, AppState state) async {
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    await tester.pump(const Duration(seconds: 10));
  }

  test('guarda e lê o roteiro, com os tempos de cada bloco', () {
    final s = VideoScript.fromJson(
        jsonDecode(jsonEncode(VideoScript.fromJson(script()).toJson()))
            as Map<String, dynamic>);
    expect(s.format, ScriptFormat.long);
    expect(s.articles.single, (id: 'materia-1', title: 'Notícia número 1'));
    expect(s.times, [(start: 3, end: 15), (start: 15, end: 65)]);
    expect(s.post, 'O chip do ano.\n\n#chip #tecnologia');
    expect(VideoScript.clock(65), '1:05');
  });

  test('espera a IA além do tempo normal e guarda no aparelho', () async {
    final state = await make(timeout: const Duration(milliseconds: 20));
    answer = () => Future.delayed(
        const Duration(milliseconds: 120), () => json(script()));
    final s = await state.writeScript(['materia-1'],
        format: ScriptFormat.short, tone: ScriptTone.news);
    expect(s!.title, 'O chip que mudou tudo');
    expect(asked.single, {
      'articleIds': ['materia-1'],
      'format': 'short',
      'tone': 'informativo',
      'language': 'pt',
    });
    expect(state.writingScript, isFalse);
    expect(state.store!.videoScripts().single.hook, 'Você viu isso?');

    // Sair da conta apaga os roteiros do aparelho.
    await state.reloadIdentity(refresh: false);
    expect(state.scripts, isEmpty);
    expect(state.store!.videoScripts(), isEmpty);
    state.dispose();
  });

  test('roteiro que chega depois de sair da conta é descartado', () async {
    final state = await make();
    final gate = Completer<http.Response>();
    answer = () => gate.future;
    final job = state.writeScript(['materia-1'],
        format: ScriptFormat.short, tone: ScriptTone.casual);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await state.reloadIdentity(refresh: false);
    gate.complete(json(script()));
    expect(await job, isNull);
    expect(state.scripts, isEmpty);
    state.dispose();
  });

  testWidgets('escolhe matérias, escreve, copia e exclui', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    final state = await make();
    await open(tester, state);

    // Sem matéria escolhida, o botão não faz nada.
    await tester.tap(find.text('Escrever roteiro'));
    await settle(tester);
    expect(asked, isEmpty);

    for (var i = 1; i <= 6; i++) {
      await tester.tap(find.text('Notícia número $i'));
      await tester.pump();
    }
    expect(state.toast.value?.message, 'Escolha no máximo 5 matérias.');
    expect(find.textContaining('5 de 5 matérias'), findsOneWidget);
    for (var i = 2; i <= 5; i++) {
      await tester.tap(find.text('Notícia número $i'));
      await tester.pump();
    }

    // A escolhida continua à vista durante a busca.
    await tester.enterText(find.byType(TextField), 'chip');
    await settle(tester);
    expect(find.text('Notícia número 9'), findsOneWidget);
    expect(find.text('Notícia número 1'), findsOneWidget);
    expect(find.text('Notícia número 2'), findsNothing);

    await tester.tap(find.text('Vídeo longo'));
    await tester.tap(find.text('Analítico'));
    await tester.pump();
    final gate = Completer<http.Response>();
    answer = () => gate.future;
    await tester.tap(find.text('Escrever roteiro'));
    await settle(tester);
    expect(find.text('O Bip está escrevendo seu roteiro'), findsOneWidget);
    expect(asked.single['articleIds'], ['materia-1']);
    expect(asked.single['format'], 'long');
    expect(asked.single['tone'], 'analitico');

    gate.complete(json(script()));
    await settle(tester);
    expect(find.text('O chip que mudou tudo'), findsOneWidget);
    expect(find.text('A empresa mostrou o chip.'), findsOneWidget);
    expect(find.text('0:15'), findsOneWidget);

    await tester.tap(find.text('Copiar roteiro'));
    await tester.pump();
    expect(copied, contains('O anúncio (0:03 – 0:15)'));
    expect(copied, contains('Imagens: Foto do evento'));
    expect(copied, endsWith('#chip #tecnologia'));

    await tester.tap(find.bySemanticsLabel('Excluir roteiro'));
    await settle(tester);
    expect(state.scripts, isEmpty);
    expect(find.text('Nenhum roteiro ainda'), findsOneWidget);
    state.toast.value!.onAction!();
    await tester.pump();
    expect(state.scripts, hasLength(1));
    expect(find.text('O chip que mudou tudo'), findsOneWidget);
    await close(tester, state);
  });

  testWidgets('mostra o erro do servidor e mantém as escolhas', (tester) async {
    final state = await make();
    await open(tester, state);
    await tester.tap(find.text('Notícia número 2'));
    await tester.pump();
    answer = () async => json({
          'error': {'message': 'O Bip já conversou bastante hoje. Volte amanhã!'}
        }, 429);
    await tester.tap(find.text('Escrever roteiro'));
    await settle(tester);
    expect(find.text('O Bip já conversou bastante hoje. Volte amanhã!'),
        findsOneWidget);
    expect(find.textContaining('1 de 5 matérias'), findsOneWidget);
    expect(state.scripts, isEmpty);
    await close(tester, state);
  });

  testWidgets('sair da tela não perde o roteiro', (tester) async {
    final state = await make();
    await open(tester, state);
    await tester.tap(find.text('Notícia número 2'));
    await tester.pump();
    final gate = Completer<http.Response>();
    answer = () => gate.future;
    await tester.tap(find.text('Escrever roteiro'));
    await settle(tester);
    rootNavigatorKey.currentState!.pop();
    await settle(tester);
    gate.complete(json(script()));
    await tester.pump();
    await tester.pump();
    expect(state.scripts, hasLength(1));
    expect(state.toast.value?.message,
        'Seu roteiro está pronto em Perfil > Roteiros.');
    await close(tester, state);
  });

  testWidgets('no plano grátis explica o Pro', (tester) async {
    final state = await make(pro: false);
    await open(tester, state);
    expect(find.text('Roteiros fazem parte do NewsHertz Pro'), findsOneWidget);
    expect(find.text('Escrever roteiro'), findsNothing);
    expect(find.text('Meus roteiros'), findsNothing);
    await close(tester, state);
  });

  testWidgets('cabe em tela pequena com letra grande', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final state = await make();
    await open(tester, state, size: const Size(320, 568));
    expect(tester.takeException(), isNull);
    await close(tester, state);
  });
}
