import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import '../data/models.dart';

/// Widgets da sequência de leitura na tela inicial do Android
/// (pequeno: a sequência e se já leu hoje; médio: a semana dia a dia).
///
/// O app grava o retrato da semana (`streak_state`) a cada vez que as
/// estatísticas mudam; o StreakWidgetProvider.kt deduz sozinho a virada do
/// dia (sequência em risco à noite, quebrada depois de um dia sem leitura).
/// No iPhone ainda não há widget de sequência: ele precisaria de um App Group
/// para ler os dados da conta.
class StreakWidgets {
  StreakWidgets._();

  static const dataKey = 'streak_state';
  static const _androidSmall = 'app.radar.radar.StreakWidgetSmall';
  static const _androidMedium = 'app.radar.radar.StreakWidgetMedium';

  static String? _last;

  /// Retrato gravado para o widget. `day` é a data local (aaaa-mm-dd) em que
  /// as estatísticas foram lidas; `perDay` vai de segunda a domingo.
  @visibleForTesting
  static Map<String, Object> snapshot(WeeklyStats week, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final perDay = List<int>.generate(
        7, (i) => i < week.perDay.length ? week.perDay[i] : 0);
    return {
      'day': _iso(today),
      'streakDays': week.streakDays,
      'readToday': perDay[today.weekday - 1] > 0,
      'scoops': week.scoops,
      'perDay': perDay,
    };
  }

  static Future<void> update(WeeklyStats week) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final data = jsonEncode(snapshot(week, DateTime.now()));
    if (data == _last) return;
    _last = data;
    try {
      await HomeWidget.saveWidgetData<String>(dataKey, data);
      await HomeWidget.updateWidget(qualifiedAndroidName: _androidSmall);
      await HomeWidget.updateWidget(qualifiedAndroidName: _androidMedium);
    } on Object catch (e) {
      _last = null;
      debugPrint('[widgets] falha ao atualizar a sequência: $e');
    }
  }

  static String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
