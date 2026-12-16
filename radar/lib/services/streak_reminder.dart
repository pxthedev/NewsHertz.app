import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../data/models.dart';
import '../l10n/app_copy.dart';

/// Quando e o que o Bip avisa sobre a sequência diária.
@immutable
class StreakReminderPlan {
  const StreakReminderPlan(
      {required this.at, required this.title, required this.body});
  final DateTime at;
  final String title;
  final String body;
}

/// Lembrete do Bip para não perder a sequência de leitura.
///
/// Notificação local agendada no próprio celular (sem servidor de push) para
/// as 20h do dia em que a sequência ainda não foi renovada. É refeita a cada
/// mudança nas estatísticas: ler hoje empurra o aviso para amanhã.
class StreakReminder {
  StreakReminder._();

  /// Hora local do aviso: ainda dá tempo de ler antes da meia-noite.
  static const hour = 20;
  static const _id = 0x5B1B;

  static final _plugin = FlutterLocalNotificationsPlugin();

  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Próximo aviso, ou null quando não há sequência a perder (zerada, ou já
  /// passou das 20h de um dia sem leitura).
  static StreakReminderPlan? plan(WeeklyStats week, DateTime now,
      {AppLanguage language = AppLanguage.portuguese}) {
    if (week.streakDays <= 0) return null;
    final i = now.weekday - 1;
    final readToday = i < week.perDay.length && week.perDay[i] > 0;
    final todayAt = DateTime(now.year, now.month, now.day, hour);
    final DateTime at;
    if (readToday) {
      at = DateTime(now.year, now.month, now.day + 1, hour);
    } else if (now.isBefore(todayAt)) {
      at = todayAt;
    } else {
      return null;
    }
    final (title, body) = _copy(language, week.streakDays);
    return StreakReminderPlan(at: at, title: title, body: body);
  }

  static (String, String) _copy(AppLanguage language, int n) =>
      switch (language) {
        AppLanguage.english => (
            'Bip: your streak is at risk 🔥',
            n == 1
                ? 'Your 1-day streak ends at midnight. Read one story with me to keep it going!'
                : 'Your $n-day streak ends at midnight. Read one story with me to keep it going!',
          ),
        AppLanguage.spanish => (
            'Bip: tu racha está en riesgo 🔥',
            n == 1
                ? 'Tu racha de 1 día termina a medianoche. ¡Lee una noticia conmigo para mantenerla!'
                : 'Tu racha de $n días termina a medianoche. ¡Lee una noticia conmigo para mantenerla!',
          ),
        AppLanguage.portuguese => (
            'Bip: sua sequência está em risco 🔥',
            n == 1
                ? 'Sua sequência de 1 dia acaba à meia-noite. Lê uma notícia comigo pra manter o fogo aceso!'
                : 'Sua sequência de $n dias acaba à meia-noite. Lê uma notícia comigo pra manter o fogo aceso!',
          ),
      };

  /// Troca o aviso agendado por [plan] (ou só cancela, se null ou desligado).
  /// Falhas não atrapalham o app.
  static Future<void> schedule(StreakReminderPlan? plan,
      {required bool enabled}) async {
    if (!supported) return;
    try {
      await _plugin.cancel(id: _id);
      if (!enabled || plan == null) return;
      await _plugin.zonedSchedule(
        id: _id,
        title: plan.title,
        body: plan.body,
        // Instante absoluto em UTC: não depende da base de fusos do aparelho.
        scheduledDate: tz.TZDateTime.from(plan.at.toUtc(), tz.UTC),
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'streak',
            'Sequência diária',
            channelDescription:
                'Aviso do Bip quando a sequência de leitura está em risco',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(threadIdentifier: 'streak'),
        ),
        // Sem alarme exato: não pede permissão extra e alguns minutos de
        // atraso não fazem diferença para um lembrete das 20h.
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    } on Object catch (e) {
      debugPrint('[streak-reminder] não foi possível agendar: $e');
    }
  }
}
