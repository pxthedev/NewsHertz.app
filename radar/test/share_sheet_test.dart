import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/data/mock_data.dart';
import 'package:radar/sheets/share_sheet.dart';

void main() {
  testWidgets('the Stories templates can be picked like in Strava',
      (tester) async {
    // A fonte quadrada dos testes alarga os rótulos dos atalhos: tela um pouco maior.
    tester.view.physicalSize = const Size(440 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('pt', 'BR'),
      supportedLocales: const [Locale('pt', 'BR')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(
        body: SingleChildScrollView(
          child: ShareSheet(article: buildMockArticles().first),
        ),
      ),
    ));
    // Sem rede nos testes: o painel não chega e o modelo de foto mostra o card do app.
    await tester.pumpAndSettle();
    expect(find.text('Foto'), findsOneWidget);
    expect(find.text('Números'), findsOneWidget);
    expect(find.text('Sticker'), findsOneWidget);
    expect(find.byType(ShareCard), findsOneWidget);
    expect(find.textContaining('Vai como sticker'), findsNothing);

    await tester.tap(find.text('Sticker'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Vai como sticker'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
