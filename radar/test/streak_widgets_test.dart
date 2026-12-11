import 'package:flutter_test/flutter_test.dart';
import 'package:radar/data/models.dart';
import 'package:radar/services/streak_widgets.dart';

void main() {
  const week = WeeklyStats(
      scoops: 3, streakDays: 5, avgLeadMinutes: 20, perDay: [1, 0, 2, 1, 0, 0, 0]);

  test('grava o dia local, a sequência e se já leu hoje', () {
    // Quinta-feira, 10/12/2026: índice 3 da semana (seg→dom).
    final s = StreakWidgets.snapshot(week, DateTime(2026, 12, 10, 21, 5));
    expect(s['day'], '2026-12-10');
    expect(s['streakDays'], 5);
    expect(s['readToday'], isTrue);
    expect(s['scoops'], 3);
    expect(s['perDay'], [1, 0, 2, 1, 0, 0, 0]);
  });

  test('sem leitura no dia, readToday fica falso', () {
    final s = StreakWidgets.snapshot(week, DateTime(2026, 12, 11, 9));
    expect(s['readToday'], isFalse);
  });

  test('completa a semana quando o backend manda menos de 7 dias', () {
    const partial = WeeklyStats(
        scoops: 0, streakDays: 1, avgLeadMinutes: 0, perDay: [1]);
    final s = StreakWidgets.snapshot(partial, DateTime(2026, 12, 7));
    expect(s['perDay'], [1, 0, 0, 0, 0, 0, 0]);
    expect(s['readToday'], isTrue);
  });
}
