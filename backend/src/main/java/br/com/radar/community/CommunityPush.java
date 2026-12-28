package br.com.radar.community;

import br.com.radar.common.ApiException;
import br.com.radar.community.CommunityNotifications.Notice;
import br.com.radar.delivery.NotificationPolicy;
import br.com.radar.delivery.PushDevices;
import br.com.radar.user.UserModels.Prefs;
import br.com.radar.user.UserRepository;
import java.time.Instant;
import java.util.Map;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/** Leva os avisos da Comunidade aos aparelhos, no máximo 3 por rodada e o resto num resumo. */
@Component
public class CommunityPush {
  private static final Logger LOG = LoggerFactory.getLogger(CommunityPush.class);
  static final int MAX_PER_ROUND = 3;

  /** Cobre uma noite de horário silencioso; mais velho que isso fica só na central de alertas. */
  static final int MAX_AGE_HOURS = 12;

  private final CommunityNotifications notifications;
  private final UserRepository users;
  private final PushDevices devices;

  public CommunityPush(
      CommunityNotifications notifications, UserRepository users, PushDevices devices) {
    this.notifications = notifications;
    this.users = users;
    this.devices = devices;
  }

  @Scheduled(
      initialDelayString = "${radar.push.community-delay-ms:30000}",
      fixedDelayString = "${radar.push.community-delay-ms:30000}",
      scheduler = br.com.radar.config.SchedulingConfig.DELIVERY)
  public void run() {
    if (!devices.configured()) return;
    for (String user : notifications.waiting(MAX_AGE_HOURS)) {
      try {
        deliver(user);
      } catch (RuntimeException e) {
        LOG.warn("Avisos da Comunidade: falha no envio: {}", e.toString());
      }
    }
  }

  private void deliver(String user) {
    Prefs prefs = null;
    try {
      prefs = users.prefs(user);
    } catch (ApiException e) {
      if (e.status.value() != 404) throw e; // sem preferências: valem os padrões
    }
    boolean wanted = prefs == null || !Boolean.FALSE.equals(prefs.communityAlerts());
    // Horário silencioso: espera, sem marcar nada como enviado.
    if (wanted
        && prefs != null
        && NotificationPolicy.nextAllowed(prefs, false, Instant.now()).isAfter(Instant.now()))
      return;
    var fresh = notifications.claim(user, MAX_AGE_HOURS);
    if (!wanted) return;
    for (Notice notice : fresh.stream().limit(MAX_PER_ROUND).toList())
      devices.send(
          notice.id(),
          user,
          notice.title(),
          notice.subtitle(),
          notice.postId() == null
              ? "radar://comunidade/perfil/" + notice.userId()
              : "radar://comunidade/publicacao/" + notice.postId(),
          notice.target());
    int rest = fresh.size() - MAX_PER_ROUND;
    if (rest > 0)
      devices.send(
          "community-" + fresh.get(MAX_PER_ROUND).id(),
          user,
          "Comunidade",
          rest == 1 ? "Mais 1 aviso novo para você" : "Mais " + rest + " avisos novos para você",
          "radar://alertas",
          Map.of());
  }
}
