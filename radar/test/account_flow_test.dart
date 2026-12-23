import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:radar/app.dart';
import 'package:radar/data/api/api_client.dart';
import 'package:radar/data/api/http_repository.dart';
import 'package:radar/data/credential_vault.dart';
import 'package:radar/data/local_store.dart';
import 'package:radar/routes.dart';
import 'package:radar/screens/account_screen.dart';
import 'package:radar/screens/onboarding/topics_screen.dart';
import 'package:radar/screens/root_shell.dart';
import 'package:radar/state/app_state.dart';
import 'package:radar/widgets/bip.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  void prepare(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> clean(WidgetTester tester, AppState state) async {
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    await tester.pump(const Duration(seconds: 1));
  }

  /// Preenche os três passos: email, senha e nome.
  Future<void> registerWith(WidgetTester tester) async {
    for (final (text, button) in [
      ('ana@example.com', 'Continuar'),
      ('Senha123', 'Continuar'),
      ('Ana', 'Criar conta'),
    ]) {
      await tester.enterText(find.byType(TextFormField), text);
      await tester.pump();
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
    }
  }

  Future<AppState> openAccount(WidgetTester tester,
      {required bool register,
      required Future<http.Response> Function(http.Request) server}) async {
    final store = await LocalStore.open(vault: MemoryCredentialVault());
    await store.setCredentials(token: 'anonymous');
    final api = ApiClient(
        baseUrl: 'https://example.test',
        store: store,
        client: MockClient(server));
    final state = AppState(repo: HttpRepository(api, store));
    await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
            locale: const Locale('pt', 'BR'),
            supportedLocales: const [Locale('pt', 'BR')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: AccountScreen(register: register))));
    return state;
  }

  BipMood mood(WidgetTester tester) =>
      tester.widget<BipAvatar>(find.byType(BipAvatar)).mood;

  testWidgets('cadastro só avança com dados válidos e o Bip tapa os olhos',
      (tester) async {
    // iPhone pequeno: o botão precisa estar visível sem rolar.
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = await openAccount(tester,
        register: true, server: (_) async => http.Response('{}', 500));
    await tester.enterText(find.byType(TextFormField), 'ana');
    await tester.pump();
    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();
    expect(find.text('Qual é o seu email?'), findsOneWidget);
    expect(mood(tester), BipMood.neutral);

    await tester.enterText(find.byType(TextFormField), 'ana@example.com');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Crie uma senha'), findsOneWidget);
    expect(mood(tester), BipMood.covering);
    await tester.enterText(find.byType(TextFormField), 'Senha12');
    await tester.pump();
    expect(find.text('Falta 1 caractere.'), findsOneWidget);
    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();
    expect(find.text('Crie uma senha'), findsOneWidget);
    await tester.tap(find.text('Mostrar'));
    await tester.pump();
    expect(mood(tester), BipMood.peeking);
    await tester.enterText(find.byType(TextFormField), 'Senha123');
    await tester.pump();
    expect(find.text('Tudo certo com a senha.'), findsOneWidget);
    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();
    expect(find.text('Como posso te chamar?'), findsOneWidget);

    // Voltar anda um passo e mantém o que foi digitado.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Tudo certo com a senha.'), findsOneWidget);
    await clean(tester, state);
  });

  testWidgets('email que já tem conta volta ao passo do email com o aviso',
      (tester) async {
    prepare(tester);
    final state = await openAccount(tester,
        register: true,
        server: (_) async => http.Response(
            jsonEncode({
              'error': {'message': 'Esse email já possui uma conta.'}
            }),
            409,
            headers: {'content-type': 'application/json; charset=utf-8'}));
    await registerWith(tester);
    expect(find.text('Qual é o seu email?'), findsOneWidget);
    expect(find.text('Esse email já possui uma conta.'), findsOneWidget);
    expect(find.text('ana@example.com'), findsOneWidget);
    expect(mood(tester), BipMood.alert);
    await clean(tester, state);
  });

  testWidgets('esqueci a senha confirma o envio sem revelar se a conta existe',
      (tester) async {
    prepare(tester);
    final calls = <String>[];
    final state =
        await openAccount(tester, register: false, server: (request) async {
      calls.add(request.url.path);
      return http.Response('', 204);
    });
    await tester.tap(find.text('Esqueci minha senha'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'ana@example.com');
    await tester.pump();
    await tester.tap(find.text('Enviar link'));
    await tester.pumpAndSettle();
    expect(calls, contains('/v1/auth/forgot-password'));
    expect(find.text('Confira seu email'), findsOneWidget);
    await tester.tap(find.text('Voltar para o login'));
    await tester.pumpAndSettle();
    expect(find.text('Que bom te ver de novo'), findsOneWidget);
    await clean(tester, state);
  });

  testWidgets(
      'cadastro por email vem antes dos interesses; Google aparece na entrada e no login',
      (tester) async {
    prepare(tester);
    final state = AppState();
    await tester.pumpWidget(RadarApp(state: state));
    expect(find.text('Continuar com Google'), findsOneWidget);
    await tester.ensureVisible(find.text('Continuar com email'));
    await tester.tap(find.text('Continuar com email'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountScreen), findsOneWidget);
    expect(find.text('Qual é o seu email?'), findsOneWidget);
    expect(find.text('O que te interessa?'), findsNothing);
    await tester.tap(find.text('Entrar'));
    await tester.pumpAndSettle();
    expect(find.text('Que bom te ver de novo'), findsOneWidget);
    expect(find.text('Continuar com Google'), findsOneWidget);
    await clean(tester, state);
  });

  testWidgets(
      'rotas e interesses não permitem contornar login, mesmo com onboarding antigo',
      (tester) async {
    prepare(tester);
    final state = AppState(onboarded: true);
    await tester.pumpWidget(RadarApp(state: state));
    expect(find.text('Continuar com email'), findsOneWidget);
    rootNavigatorKey.currentState!.pushNamed(Routes.editTopics);
    await tester.pumpAndSettle();
    expect(find.text('Que bom te ver de novo'), findsOneWidget);
    expect(find.text('Tópicos seguidos'), findsNothing);
    state.completeOnboarding();
    // O valor legado não concede acesso à conta.
    expect(state.isAccount, isFalse);
    await clean(tester, state);
  });

  for (final register in [false, true]) {
    testWidgets(
        register
            ? 'cadastro novo vai para interesses e não conclui onboarding'
            : 'login de conta com preferências salvas pula o onboarding',
        (tester) async {
      prepare(tester);
      final store = await LocalStore.open(vault: MemoryCredentialVault());
      final calls = <String>[];
      final api = ApiClient(
          baseUrl: 'https://example.test',
          store: store,
          client: MockClient((request) async {
            calls.add(request.url.path);
            // Conta nova ainda não tem preferências no servidor.
            if (register && request.url.path == '/v1/me/prefs') {
              return http.Response(
                  jsonEncode({
                    'error': {'message': 'Não encontrado.'}
                  }),
                  404,
                  headers: {'content-type': 'application/json'});
            }
            final body = request.url.path.startsWith('/v1/auth/')
                ? {'token': 'access', 'refreshToken': 'refresh'}
                : request.url.path == '/v1/me'
                    ? {
                        'id': 'user-1',
                        'name': 'Ana',
                        'email': 'ana@example.com',
                        'createdAt': '2026-11-16T12:00:00Z'
                      }
                    : request.url.path == '/v1/me/prefs'
                        ? {
                            'topics': ['ia', 'seguranca', 'programacao']
                          }
                        : <String, Object>{};
            return http.Response(jsonEncode(body), 200,
                headers: {'content-type': 'application/json'});
          }));
      final repo = HttpRepository(api, store);
      final state = AppState(repo: repo, store: store);
      await tester.pumpWidget(AppScope(
          state: state,
          child: MaterialApp(
              locale: const Locale('pt', 'BR'),
              supportedLocales: const [Locale('pt', 'BR')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: AccountScreen(register: register))));
      final fields = find.byType(TextFormField);
      if (register) {
        await registerWith(tester);
        expect(store.isAccount, isTrue);
        expect(find.text('Pronto, Ana!'), findsOneWidget);
        await tester.tap(find.text('Escolher meus tópicos'));
      } else {
        await tester.enterText(fields.at(0), 'ana@example.com');
        await tester.enterText(fields.at(1), 'Senha123');
        await tester.pump();
        await tester.tap(find.text('Entrar'));
      }
      await tester.pumpAndSettle();
      expect(store.isAccount, isTrue);
      if (register) {
        expect(find.byType(TopicsScreen), findsOneWidget);
        expect(find.text('O que te interessa?'), findsOneWidget);
        expect(state.onboarded, isFalse);
      } else {
        expect(find.byType(TopicsScreen), findsNothing);
        expect(find.byType(RootShell), findsOneWidget);
        expect(state.onboarded, isTrue);
      }
      expect(calls, contains(register ? '/v1/auth/upgrade' : '/v1/auth/login'));
      await clean(tester, state);
    });
  }

  testWidgets('erro de credenciais mantém usuário no login', (tester) async {
    prepare(tester);
    final store = await LocalStore.open(vault: MemoryCredentialVault());
    await store.setCredentials(token: 'anonymous');
    final api = ApiClient(
        baseUrl: 'https://example.test',
        store: store,
        client: MockClient((_) async => http.Response(
            jsonEncode({
              'error': {'message': 'Entre novamente para continuar.'}
            }),
            401,
            headers: {'content-type': 'application/json'})));
    final state = AppState(repo: HttpRepository(api, store));
    await tester.pumpWidget(AppScope(
        state: state,
        child: const MaterialApp(
            locale: Locale('pt', 'BR'),
            supportedLocales: [Locale('pt', 'BR')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: AccountScreen())));
    await tester.enterText(find.byType(TextFormField).at(0), 'ana@example.com');
    await tester.enterText(find.byType(TextFormField).at(1), 'senha-errada');
    await tester.pump();
    await tester.tap(find.text('Entrar'));
    await tester.pumpAndSettle();
    expect(store.isAccount, isFalse);
    expect(find.byType(TopicsScreen), findsNothing);
    expect(
        find.text(
            'Email ou senha não conferem. Tente de novo ou crie uma nova senha.'),
        findsOneWidget);
    await clean(tester, state);
  });
}
