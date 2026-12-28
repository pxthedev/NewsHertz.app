package br.com.radar.content;

import br.com.radar.common.ApiException;
import br.com.radar.delivery.NotificationPolicy;
import br.com.radar.delivery.PushDevices;
import br.com.radar.user.UserModels.AlertRequest;
import br.com.radar.user.UserModels.Prefs;
import br.com.radar.user.UserRepository;
import java.time.*;
import java.util.Map;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/**
 * Deixa o briefing pronto no primeiro horário de resumo da pessoa e avisa. Só para quem ouviu algum
 * nos últimos 7 dias: narrar para quem não ouve gastaria a cota da voz à toa. Sem horário de
 * resumo, não prepara nem avisa.
 */
@Component
public class BriefingMorning {
  private static final Logger LOG = LoggerFactory.getLogger(BriefingMorning.class);

  /** A narração leva alguns minutos, então começa antes do horário. */
  static final Duration AHEAD = Duration.ofMinutes(15);

  /** Passou muito do horário (servidor parado, por exemplo): não avisa mais. */
  static final Duration LATE = Duration.ofHours(3);

  private final Briefing briefing;
  private final UserRepository users;
  private final PushDevices devices;
  private final boolean enabled;
  private final Clock clock;

  @Autowired
  public BriefingMorning(
      Briefing briefing,
      UserRepository users,
      PushDevices devices,
      @Value("${radar.briefing.morning-enabled:true}") boolean enabled) {
    this(briefing, users, devices, enabled, Clock.systemUTC());
  }

  BriefingMorning(
      Briefing briefing, UserRepository users, PushDevices devices, boolean enabled, Clock clock) {
    this.briefing = briefing;
    this.users = users;
    this.devices = devices;
    this.enabled = enabled;
    this.clock = clock;
  }

  @Scheduled(
      initialDelay = 60_000,
      fixedDelay = 60_000,
      scheduler = br.com.radar.config.SchedulingConfig.DELIVERY)
  public void run() {
    if (!enabled || !briefing.enabled()) return;
    for (String user : briefing.listenersWithoutToday()) guarded(() -> prepare(user));
    for (String user : briefing.unannounced()) guarded(() -> announce(user));
  }

  private void prepare(String user) {
    Duration left = untilDue(prefs(user));
    if (left != null && left.compareTo(AHEAD) <= 0 && left.negated().compareTo(LATE) < 0)
      briefing.prepare(user, false);
  }

  private void announce(String user) {
    Prefs prefs = prefs(user);
    Duration left = untilDue(prefs);
    if (left == null || left.isPositive() || left.negated().compareTo(LATE) >= 0) return;
    Instant now = clock.instant();
    if (NotificationPolicy.nextAllowed(prefs, false, now).isAfter(now)) return;
    var status = briefing.status(user);
    if (!status.status().equals("ready") || !briefing.announce(user)) return;
    String title = "Seu briefing de hoje está pronto";
    String body =
        status.stories()
            + (status.stories() == 1 ? " notícia em " : " notícias em ")
            + length(status.durationSeconds())
            + ": "
            + status.chapters().getFirst().title();
    if (body.length() > 300) body = body.substring(0, 299).strip() + "…";
    String id = users.createAlert(new AlertRequest(user, null, "digest", null, title, body));
    if (devices.configured())
      devices.send(id, user, title, body, "radar://briefing", Map.of("open", "briefing"));
  }

  static String length(int seconds) {
    if (seconds < 60) return "menos de 1 minuto";
    long minutes = Math.round(seconds / 60.0);
    return minutes == 1 ? "1 minuto" : minutes + " minutos";
  }

  private Prefs prefs(String user) {
    try {
      return users.prefs(user);
    } catch (ApiException e) {
      if (e.status.value() == 404) return null;
      throw e;
    }
  }

  /** Quanto falta para o primeiro resumo do dia (negativo: já passou); nulo sem horário. */
  Duration untilDue(Prefs prefs) {
    if (prefs == null || prefs.digestTimes().isEmpty()) return null;
    var first = prefs.digestTimes().stream().map(LocalTime::parse).min(LocalTime::compareTo).get();
    var now = clock.instant().atZone(ContentService.ZONE);
    return Duration.between(now, now.toLocalDate().atTime(first).atZone(ContentService.ZONE));
  }

  private static void guarded(Runnable work) {
    try {
      work.run();
    } catch (RuntimeException e) {
      LOG.warn("Briefing da manhã: {}", e.toString());
    }
  }
}
