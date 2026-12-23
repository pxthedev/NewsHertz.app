import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:radar/widgets/web_safe_area.dart';

void main() {
  Future<MediaQueryData> pump(WidgetTester tester,
      {ValueNotifier<EdgeInsets>? insets, double keyboard = 0}) async {
    late MediaQueryData seen;
    await tester.pumpWidget(MediaQuery(
      data: MediaQueryData(viewInsets: EdgeInsets.only(bottom: keyboard)),
      child: WebSafeArea(
        insets: insets,
        child: Builder(builder: (context) {
          seen = MediaQuery.of(context);
          return const SizedBox.shrink();
        }),
      ),
    ));
    return seen;
  }

  const iphone = EdgeInsets.only(top: 59, bottom: 34);

  testWidgets('repassa o notch e a barra inferior', (tester) async {
    final media = await pump(tester, insets: ValueNotifier(iphone));
    expect(media.padding, iphone);
    expect(media.viewPadding, iphone);
  });

  testWidgets('teclado aberto cobre a barra inferior', (tester) async {
    final media =
        await pump(tester, insets: ValueNotifier(iphone), keyboard: 300);
    expect(media.padding, const EdgeInsets.only(top: 59));
    expect(media.viewPadding, iphone);
  });

  testWidgets('fora do navegador não mexe em nada', (tester) async {
    expect((await pump(tester)).padding, EdgeInsets.zero);
  });
}
