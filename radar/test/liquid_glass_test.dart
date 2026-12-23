import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/widgets/liquid_glass.dart';
import 'package:radar/widgets/primitives.dart';
import 'package:radar/widgets/system.dart';

Widget _app(TargetPlatform platform, Widget child) => MaterialApp(
      theme: ThemeData(platform: platform),
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  testWidgets('no iPhone a tab bar e os botões redondos são de vidro',
      (tester) async {
    await tester.pumpWidget(_app(
      TargetPlatform.iOS,
      Column(mainAxisSize: MainAxisSize.min, children: [
        FloatingTabBar(index: 0, onTap: (_) {}),
        const CircleButton(icon: Icons.ios_share, label: 'Compartilhar'),
      ]),
    ));
    expect(find.byType(LiquidGlass), findsNWidgets(2));
    expect(find.byType(BackdropFilter), findsNWidgets(2));
  });

  testWidgets('no Android a tab bar também é de vidro', (tester) async {
    await tester.pumpWidget(
        _app(TargetPlatform.android, FloatingTabBar(index: 0, onTap: (_) {})));
    expect(find.byType(LiquidGlass), findsOneWidget);
  });

  testWidgets('tocar numa aba avisa o índice e anima sem erro', (tester) async {
    var selected = 0;
    await tester.pumpWidget(_app(
      TargetPlatform.iOS,
      StatefulBuilder(
        builder: (context, setState) => FloatingTabBar(
            index: selected, onTap: (i) => setState(() => selected = i)),
      ),
    ));
    await tester.tap(find.byIcon(Icons.bookmark_border));
    await tester.pumpAndSettle();
    // Bip, Agora, Comunidade, Salvos, Perfil.
    expect(selected, 3);
  });

  testWidgets('arrastar a lente pela barra escolhe a aba onde o dedo solta',
      (tester) async {
    var selected = 0;
    await tester.pumpWidget(_app(
      TargetPlatform.iOS,
      SizedBox(
        width: 400,
        child: StatefulBuilder(
          builder: (context, setState) => FloatingTabBar(
              index: selected, onTap: (i) => setState(() => selected = i)),
        ),
      ),
    ));
    final bar = tester.getRect(find.byType(FloatingTabBar));
    final gesture =
        await tester.startGesture(Offset(bar.left + 40, bar.center.dy));
    await tester.pump(const Duration(milliseconds: 200));
    // Durante o gesto a lente de vidro aparece por cima da barra.
    await gesture.moveTo(Offset(bar.right - 60, bar.center.dy));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byType(BackdropFilter), findsNWidgets(2));
    await gesture.up();
    await tester.pumpAndSettle();
    // Solta sobre a última aba (Perfil).
    expect(selected, 4);
    // Assentada, a lente volta a ser a pílula e some o segundo vidro.
    expect(find.byType(BackdropFilter), findsOneWidget);
  });
}
