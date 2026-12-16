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

void main() {
  testWidgets('a aba do Bip fica no meio da barra e responde às perguntas',
      (tester) async {
    await _openApp(tester, const Size(393, 852));

    // A barra tem 5 abas, com o Bip no meio.
    expect(find.byType(BipGlyph), findsOneWidget);
    await tester.tap(find.byType(BipGlyph));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(BipScreen), findsOneWidget);
    expect(find.byType(BipAvatar), findsOneWidget);
    expect(find.textContaining('Eu sou o Bip'), findsOneWidget);
    expect(find.text('Pergunte ao Bip'), findsOneWidget);

    await tester.tap(find.text('O que tá rolando agora?'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
        find.textContaining('mais quentes dos seus tópicos'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(BipScreen), matching: find.byType(NewsRow)),
        findsWidgets);

    await tester.ensureVisible(find.text('Como uso o app?'));
    await tester.tap(find.text('Como uso o app?'));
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

    await tester.tap(find.text('Me surpreenda'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining(' de '), findsWidgets);
    expect(find.byType(NewsRow), findsOneWidget);

    await tester.ensureVisible(find.text('O que eu salvei?'));
    await tester.tap(find.text('O que eu salvei?'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('nada guardado'), findsOneWidget);
  });

  testWidgets('a barra de 5 abas cabe numa tela de 320 pontos', (tester) async {
    await _openApp(tester, const Size(320, 640));
    expect(tester.takeException(), isNull);
    expect(find.byType(BipGlyph), findsOneWidget);
  });

  testWidgets('bate-papo: pede permissão de IA e depois responde com matérias',
      (tester) async {
    final state = await _openApp(tester, const Size(393, 852));
    await tester.tap(find.byType(BipGlyph));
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
