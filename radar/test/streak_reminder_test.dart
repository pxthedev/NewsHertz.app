import 'package:flutter_test/flutter_test.dart';
import 'package:radar/data/models.dart';
import 'package:radar/l10n/app_copy.dart';
import 'package:radar/services/streak_reminder.dart';

WeeklyStats _week({required int streak, List<int>? perDay}) => WeeklyStats(
    scoops: 0,
    streakDays: streak,
    avgLeadMinutes: 0,
    perDay: perDay ?? const [0, 0, 0, 0, 0, 0, 0]);

void main() {
  // Quarta-feira, 16/12/2026 (índice 2 em perDay).
  final morning = DateTime(2026, 12, 16, 9, 30);
  final night = DateTime(2026, 12, 16, 21, 0);

  test('sem ler hoje: o Bip avisa às 20h do mesmo dia', () {
    final plan = StreakReminder.plan(_week(streak: 5), morning)!;
    expect(plan.at, DateTime(2026, 12, 16, 20));
    expect(plan.title, contains('Bip'));
    expect(plan.body, contains('5 dias'));
    expect(plan.body, contains('meia-noite'));
  });

  test('já leu hoje: o aviso passa para amanhã às 20h', () {
    final plan = StreakReminder.plan(
        _week(streak: 6, perDay: const [1, 1, 1, 0, 0, 0, 0]), night)!;
    expect(plan.at, DateTime(2026, 12, 17, 20));
    expect(plan.body, contains('6 dias'));
  });

  test('virada do mês também cai no dia seguinte', () {
    final plan = StreakReminder.plan(
        _week(streak: 2, perDay: const [0, 0, 0, 1, 0, 0, 0]),
        DateTime(2026, 12, 31, 10))!;
    expect(plan.at, DateTime(2027, 1, 1, 20));
  });

  test('sem sequência ou depois das 20h sem leitura: nada a avisar', () {
    expect(StreakReminder.plan(_week(streak: 0), morning), isNull);
    expect(StreakReminder.plan(_week(streak: 3), night), isNull);
  });

  test('texto no idioma do app e no singular', () {
    final en = StreakReminder.plan(_week(streak: 1), morning,
        language: AppLanguage.english)!;
    expect(en.body, contains('1-day streak'));
    final es = StreakReminder.plan(_week(streak: 4), morning,
        language: AppLanguage.spanish)!;
    expect(es.body, contains('4 días'));
    final pt = StreakReminder.plan(_week(streak: 1), morning)!;
    expect(pt.body, contains('1 dia acaba'));
  });
}
