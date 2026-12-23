import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/data/api/api_client.dart';
import 'package:radar/data/api/http_repository.dart';
import 'package:radar/data/credential_vault.dart';
import 'package:radar/data/local_store.dart';
import 'package:radar/data/models.dart';
import 'package:radar/screens/profile_screen.dart';
import 'package:radar/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "Cancele quando quiser": a renovação do Pro é cancelada pelo Perfil.
void main() {
  const row = 'Cancelar assinatura do Pro';

  test('lê a renovação e a validade do plano', () {
    final me = UserProfile.fromJson({
      'id': 'conta-123',
      'name': 'Ana',
      'createdAt': '2026-12-01T10:00:00Z',
      'plan': {
        'id': 'pro',
        'renews': true,
        'expiresAt': '2027-01-22T03:00:00Z',
      },
    });
    expect(me.proRenews, isTrue);
    expect(me.proExpiresAt!.toUtc(), DateTime.utc(2027, 1, 22, 3));
  });

  for (final status in [204, 404, 502]) {
    testWidgets('cancelar o Pro com resposta $status', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = await LocalStore.open(vault: MemoryCredentialVault());
      await store.setCredentials(
          token: 'account', refreshToken: 'refresh', isAccount: true);
      final calls = <String>[];
      final api = ApiClient(
          baseUrl: 'https://example.test',
          store: store,
          client: MockClient((request) async {
            calls.add('${request.method} ${request.url.path}');
            return status == 204
                ? http.Response('', 204)
                : http.Response(
                    jsonEncode({
                      'error': {'message': 'Falhou no servidor.'}
                    }),
                    status,
                    headers: {'content-type': 'application/json'});
          }));
      final state = AppState(
          repo: HttpRepository(api, store), store: store, onboarded: true)
        ..isPro = true
        ..proRenews = true
        ..proExpiresAt = DateTime(2027, 1, 22);
      await tester.pumpWidget(AppScope(
          state: state,
          child: const MaterialApp(
              locale: Locale('pt', 'BR'),
              supportedLocales: [Locale('pt', 'BR')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: Scaffold(body: ProfileScreen()))));

      await tester.scrollUntilVisible(find.text(row), 280);
      await tester.tap(find.text(row));
      await tester.pumpAndSettle();
      expect(find.textContaining('continua até 22 de jan. de 2027'), findsOneWidget);
      await tester.tap(find.text('Manter assinatura'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);

      await tester.tap(find.text(row));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelar assinatura'));
      await tester.pumpAndSettle();
      expect(calls, ['DELETE /v1/me/pro']);

      if (status == 502) {
        expect(state.proRenews, isTrue);
        expect(find.text('Falhou no servidor.'), findsOneWidget);
      } else {
        expect(state.proRenews, isFalse);
        expect(state.isPro, isTrue);
        expect(find.text(row), findsNothing);
        expect(find.text('Pro ativo até'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
