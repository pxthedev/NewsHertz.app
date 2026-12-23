package br.com.radar.delivery;

import static br.com.radar.common.PostgresStore.*;

import br.com.radar.common.*;
import br.com.radar.common.PostgresStore.*;
import br.com.radar.content.ContentModels.Article;
import br.com.radar.content.ContentRepository;
import br.com.radar.user.UserModels.Prefs;
import br.com.radar.user.UserRepository;
import java.time.*;
import java.util.*;
import org.slf4j.*;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/**
 * Notícias novas para quem instalou o PWA. Faz no servidor o que o app nativo faz no próprio
 * celular (NewsAlerts, no Flutter): olha o feed dos tópicos da pessoa e avisa o que ainda não tinha
 * aparecido, no máximo 3 por rodada e o resto num resumo.
 *
 * <p>Não depende de DELIVERY_ENABLED; sem as chaves WEB_PUSH_* não faz nada.
 */
@Component
public class WebPushNews {
  private static final Logger LOG = LoggerFactory.getLogger(WebPushNews.class);
  static final int MAX_PER_ROUND = 3;
  private static final int FEED = 10;
  private static final int REMEMBER = 60;
  private static final Duration RECENT = Duration.ofHours(6);

  private final PostgresStore store;
  private final JsonStore json;
  private final ContentRepository content;
  private final UserRepository users;
  private final WebPushClient client;

  public WebPushNews(
      PostgresStore store,
      JsonStore json,
      ContentRepository content,
      UserRepository users,
      WebPushClient client) {
    this.store = store;
    this.json = json;
    this.content = content;
    this.users = users;
    this.client = client;
  }

  @Scheduled(
      initialDelayString = "${radar.push.web-delay-ms:300000}",
      fixedDelayString = "${radar.push.web-delay-ms:300000}",
      scheduler = br.com.radar.config.SchedulingConfig.DELIVERY)
  public void run() {
    if (!client.configured()) return;
    for (var device : store.query(store.collection("pushTokens").whereEqualTo("kind", "webpush"))) {
      try {
        check(device);
      } catch (Exception e) {
        // Um aparelho com problema não segura os outros. O id é um hash, sem dado pessoal.
        LOG.warn("Web Push: falha no aparelho {}: {}", device.getId(), e.toString());
      }
    }
  }

  private void check(DocumentSnapshot device) throws Exception {
    String user = device.getString("userId");
    Prefs prefs;
    try {
      prefs = users.prefs(user);
    } catch (ApiException e) {
      return; // Ainda não terminou o onboarding.
    }
    // Horário silencioso: espera, sem marcar nada como visto.
    if (NotificationPolicy.nextAllowed(prefs, false, Instant.now()).isAfter(Instant.now())) return;
    var items =
        content
            .feed(user, "for-you", prefs.showRumors(), null, null, null, FEED, prefs.topics())
            .items();
    if (items.isEmpty()) return;
    List<String> seen =
        device.get("seen") instanceof List<?> list
            ? list.stream().map(Object::toString).toList()
            : null;
    var fresh = fresh(items, seen, Instant.now());
    if (seen != null && fresh.isEmpty()) return;
    // Grava antes de enviar: melhor perder um aviso do que repetir a cada rodada.
    await(device.getReference().update(map("seen", remember(items, seen))));
    if (fresh.isEmpty()) return;
    var to = json.read(device.getString("token"), WebPushClient.Subscription.class);
    for (var message : messages(fresh)) {
      if (client.send(to, message) == WebPushClient.Result.GONE) {
        await(device.getReference().delete());
        return;
      }
    }
  }

  /**
   * O que não estava no feed na rodada anterior, da mais recente para a mais antiga. Na primeira
   * rodada ({@code seen} nulo) não há o que comparar: nada é avisado. Matéria antiga que só entrou
   * no feed agora (a pessoa seguiu um tópico novo) também não.
   */
  static List<Article> fresh(List<Article> items, List<String> seen, Instant now) {
    if (seen == null) return List.of();
    return items.stream()
        .filter(a -> !seen.contains(a.id()) && a.publishedAt().isAfter(now.minus(RECENT)))
        .toList();
  }

  static List<String> remember(List<Article> items, List<String> seen) {
    var ids = new LinkedHashSet<String>();
    items.forEach(a -> ids.add(a.id()));
    if (seen != null) ids.addAll(seen);
    return ids.stream().limit(REMEMBER).toList();
  }

  static List<Map<String, String>> messages(List<Article> fresh) {
    var out = new ArrayList<Map<String, String>>();
    fresh.stream()
        .limit(MAX_PER_ROUND)
        .forEach(
            a ->
                out.add(
                    Map.of(
                        "title", a.title(),
                        "body", a.summary().isEmpty() ? "" : cut(a.summary().getFirst()),
                        "articleId", a.id())));
    int rest = fresh.size() - out.size();
    if (rest > 0)
      out.add(
          Map.of(
              "title",
              "NewsHertz",
              "body",
              rest == 1
                  ? "Mais 1 notícia nova nos seus tópicos"
                  : "Mais " + rest + " notícias novas nos seus tópicos"));
    return out;
  }

  /** A mensagem cifrada precisa caber em 4 KB. */
  private static String cut(String text) {
    return text.length() <= 300 ? text : text.substring(0, 299).strip() + "…";
  }
}
