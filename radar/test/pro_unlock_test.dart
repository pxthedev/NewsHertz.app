import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/data/api/api_client.dart';
import 'package:radar/data/api/http_repository.dart';
import 'package:radar/data/credential_vault.dart';
import 'package:radar/data/local_store.dart';
import 'package:radar/screens/root_shell.dart';
import 'package:radar/state/app_state.dart';
import 'package:radar/widgets/system.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Depois de pagar no site, o Pro aparece no app sem precisar fechá-lo.
void main() {
  late bool pro;
  late bool offline;
  late int asked;

  Future<AppState> open() async {
    SharedPreferences.setMockInitialValues({});
    pro = false;
    offline = false;
    asked = 0;
    final store = await LocalStore.open(vault: MemoryCredentialVault());
    await store.setCredentials(
        token: 'account', refreshToken: 'refresh', isAccount: true);
    final api = ApiClient(
        baseUrl: 'https://example.test',
        store: store,
        client: MockClient((request) async {
          if (request.url.path != '/v1/me') return http.Response('{}', 404);
          asked++;
          if (offline) throw http.ClientException('sem internet');
          return http.Response(
              jsonEncode({
                'id': 'conta-123',
                'name': 'Ana',
                'createdAt': '2026-12-01T10:00:00Z',
                'verified': pro,
                'plan': {
                  'id': pro ? 'pro' : 'free',
                  'renews': pro,
                  'expiresAt': pro ? '2027-01-27T03:00:00Z' : null,
                },
              }),
              200,
              headers: {'content-type': 'application/json'});
        }));
    return AppState(
        repo: HttpRepository(api, store), store: store, onboarded: true);
  }

  Future<void> close(WidgetTester tester, AppState state) async {
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('confere o plano até o pagamento cair e então para',
      (tester) async {
    final state = await open();
    state.waitForPro();
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(asked, 1);
    expect(state.isPro, isFalse);
    expect(state.toast.value, isNull);

    pro = true;
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(state.isPro, isTrue);
    expect(state.isVerified, isTrue);
    expect(state.proRenews, isTrue);
    expect(state.toast.value?.message, 'NewsHertz Pro liberado!');

    await tester.pump(const Duration(minutes: 2));
    expect(asked, 2);
    await close(tester, state);
  });

  testWidgets('desiste depois de 15 minutos sem pagamento', (tester) async {
    final state = await open();
    state.waitForPro();
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(seconds: 10));
    }
    expect(asked, 90);
    expect(state.isPro, isFalse);
    await close(tester, state);
  });

  testWidgets('sem internet mantém o plano que já aparecia', (tester) async {
    final state = await open();
    state.isPro = true;
    offline = true;
    await tester.runAsync(state.refreshPlan);
    expect(asked, greaterThan(0));
    expect(state.isPro, isTrue);
    await close(tester, state);
  });

  for (final path in ['voltar ao app', 'abrir o Perfil']) {
    testWidgets('$path mostra o Pro liberado', (tester) async {
      final state = await open();
      await tester.pumpWidget(AppScope(
          state: state,
          child: const MaterialApp(
              locale: Locale('pt', 'BR'),
              supportedLocales: [Locale('pt', 'BR')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: RootShell())));
      await tester.pump(const Duration(seconds: 1));
      asked = 0;
      pro = true;
      if (path == 'voltar ao app') {
        for (final s in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
        }
      } else {
        tester.widget<FloatingTabBar>(find.byType(FloatingTabBar)).onTap(profileTab);
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(asked, 1);
      expect(state.isPro, isTrue);
      await close(tester, state);
    });
  }
}
