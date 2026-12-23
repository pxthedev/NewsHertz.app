import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/data/mock_repository.dart';
import 'package:radar/data/models.dart';
import 'package:radar/state/app_state.dart';
import 'package:radar/widgets/streak_fire.dart';
import 'package:radar/widgets/system.dart';

WeeklyStats _week(int streak) => WeeklyStats(
    scoops: 0,
    streakDays: streak,
    avgLeadMinutes: 0,
    perDay: const [0, 0, 0, 0, 0, 0, 0]);

Widget _host(AppState state, {bool still = false}) => AppScope(
      state: state,
      child: MaterialApp(
        locale: const Locale('pt', 'BR'),
        supportedLocales: const [Locale('pt', 'BR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: still),
            child: const OverlayHost(child: SizedBox.expand()),
          ),
        ),
      ),
    );

void main() {
  test('o fogo aparece só a cada 10 dias e uma vez no dia', () async {
    for (final (before, expected) in [(9, 10), (19, 20), (10, null), (0, null)]) {
      final state = AppState(repo: MockRepository())..week = _week(before);
      await state.confirmRead('a');
      expect(state.streakFire.value, expected, reason: 'de $before dias');
      state.streakFire.value = null;
      await state.confirmRead('b');
      await state.confirmRead('a');
      expect(state.streakFire.value, isNull);
      state.dispose();
    }
  });

  testWidgets('sobe na tela com os dias e some sozinho', (tester) async {
    final state = AppState(repo: MockRepository());
    await tester.pumpWidget(_host(state));
    expect(find.byType(StreakFire), findsNothing);
    state.streakFire.value = 10;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.text('10'), findsOneWidget);
    expect(find.text('10 dias seguidos!'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2500));
    await tester.pump();
    expect(find.byType(StreakFire), findsNothing);
  });

  testWidgets('um toque fecha antes do fim', (tester) async {
    final state = AppState(repo: MockRepository());
    await tester.pumpWidget(_host(state));
    state.streakFire.value = 20;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.tap(find.byType(StreakFire));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(state.streakFire.value, isNull);
  });

  testWidgets('com "reduzir movimento" aparece parado e fecha', (tester) async {
    final state = AppState(repo: MockRepository());
    await tester.pumpWidget(_host(state, still: true));
    state.streakFire.value = 30;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    expect(find.text('30 dias seguidos!'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.byType(StreakFire), findsNothing);
  });
}
