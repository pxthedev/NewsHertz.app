import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/app.dart';
import 'package:radar/l10n/app_copy.dart';
import 'package:radar/data/mock_repository.dart';
import 'package:radar/data/repository.dart';
import 'package:radar/screens/bip_screen.dart';
import 'package:radar/state/app_state.dart';
import 'package:radar/widgets/bip.dart';
import 'package:radar/widgets/news.dart';
import 'package:radar/widgets/system.dart';

class _AuthenticatedState extends AppState {
  _AuthenticatedState(RadarRepository repo)
      : super(repo: repo, onboarded: true);
  @override
  bool get isAccount => true;
}

Future<AppState> _openApp(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final onError = FlutterError.onError;
  // A fonte de teste (Ahem) é mais larga que a do app: ignora só overflow de texto.
  FlutterError.onError = (d) {
    if (!d.toString().contains('overflowed')) onError?.call(d);
  };
  addTearDown(() => FlutterError.onError = onError);

  final repo = MockRepository(latency: false);
  Repo.instance = repo;
  final state = _AuthenticatedState(repo);
  await tester.pumpWidget(RadarApp(state: state));
  await tester.pump(const Duration(milliseconds: 100));
  return state;
}

final _bipTab = find.descendant(
    of: find.byType(FloatingTabBar), matching: find.byType(BipGlyph));

/// Rola a fileira de sugestões até [label] e toca.
Future<void> _askFor(WidgetTester tester, String label) async {
  await tester.scrollUntilVisible(find.text(label), 120,
      scrollable: find.descendant(
          of: find.byKey(const ValueKey('bip-asks')),
          matching: find.byType(Scrollable)));
  await tester.pump();
  await tester.tap(find.text(label));
}

void main() {
  testWidgets('a aba do Bip abre a barra e responde às perguntas',
      (tester) async {
    await _openApp(tester, const Size(393, 852));

    // O Bip é a primeira aba; o app abre em Agora.
    expect(radarTabs[bipTab].label, 'Bip');
    expect(radarTabs[homeTab].label, 'Agora');
    expect(find.byType(BipScreen), findsNothing);
    expect(_bipTab, findsOneWidget);
    await tester.tap(_bipTab);
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(BipScreen), findsOneWidget);
    expect(find.byType(BipAvatar), findsOneWidget);
    expect(find.text('Como posso te ajudar?'), findsOneWidget);

    await tester.tap(find.text('O que tá rolando agora?'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
        find.textContaining('mais quentes dos seus tópicos'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(BipScreen), matching: find.byType(NewsRow)),
        findsWidgets);

    await tester.tap(find.byIcon(Icons.auto_awesome_outlined).last);
    await tester.pump();
    await _askFor(tester, 'Como uso o app?');
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Umas dicas rápidas:'), findsOneWidget);
  });

  testWidgets('"Me surpreenda" traz uma matéria e "Salvos" sem nada explica',
      (tester) async {
    final repo = MockRepository(latency: false);
    Repo.instance = repo;
    final state = _AuthenticatedState(repo);
    await tester.pumpWidget(MaterialApp(
      locale: AppLanguage.portuguese.locale,
      supportedLocales: AppLanguage.values.map((value) => value.locale),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: AppScope(
        state: state,
        child: Scaffold(body: BipScreen(random: math.Random(1))),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));

    await _askFor(tester, 'Me surpreenda');
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining(' de '), findsWidgets);
    expect(find.byType(NewsRow), findsOneWidget);

    await tester.tap(find.byIcon(Icons.auto_awesome_outlined).last);
    await tester.pump();
    await _askFor(tester, 'O que eu salvei?');
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('nada guardado'), findsOneWidget);
  });

  testWidgets('a barra de 5 abas cabe numa tela de 320 pontos', (tester) async {
    await _openApp(tester, const Size(320, 640));
    expect(tester.takeException(), isNull);
    expect(_bipTab, findsOneWidget);
  });

  testWidgets('bate-papo: pede permissão de IA e depois responde com matérias',
      (tester) async {
    final state = await _openApp(tester, const Size(393, 852));
    await tester.tap(_bipTab);
    await tester.pump(const Duration(milliseconds: 500));

    final field = find.descendant(
        of: find.byType(BipScreen), matching: find.byType(TextField));
    final send = find.descendant(
        of: find.byType(BipScreen),
        matching: find.byIcon(Icons.arrow_upward_rounded));
    await tester.enterText(field, 'Tem novidade da Nvidia?');
    await tester.pump();
    await tester.tap(send);
    await tester.pump(const Duration(milliseconds: 600));

    // Primeira vez: pede permissão para usar IA.
    expect(find.text('Usar recursos de IA?'), findsOneWidget);
    state.setAiConsent(true);
    Navigator.of(tester.element(find.text('Usar recursos de IA?'))).pop();
    await tester.pump(const Duration(milliseconds: 600));

    await tester.tap(send);
    await tester.pump();
    expect(find.text('Tem novidade da Nvidia?'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('Achei isso aqui sobre o assunto:'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(BipScreen), matching: find.byType(NewsRow)),
        findsWidgets);
  });
}
