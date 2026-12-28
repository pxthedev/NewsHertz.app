package br.com.radar.delivery;

import static br.com.radar.common.PostgresStore.*;

import br.com.radar.common.*;
import br.com.radar.common.PostgresStore.*;
import java.util.*;
import org.slf4j.*;
import org.springframework.stereotype.Component;

/**
 * Envia um aviso a todos os aparelhos da pessoa: PWA por Web Push e app nativo pelo webhook de
 * push, cada um só quando está configurado.
 */
@Component
public class PushDevices {
  private static final Logger LOG = LoggerFactory.getLogger(PushDevices.class);

  private final PostgresStore store;
  private final JsonStore json;
  private final WebPushClient web;
  private final PushSender sender;

  public PushDevices(PostgresStore store, JsonStore json, WebPushClient web, PushSender sender) {
    this.store = store;
    this.json = json;
    this.web = web;
    this.sender = sender;
  }

  public boolean configured() {
    return web.configured() || sender.available();
  }

  /** {@code target} diz ao app o que abrir. Um aparelho com problema não impede os outros. */
  public void send(
      String id, String user, String title, String body, String link, Map<String, String> target) {
    var message = new LinkedHashMap<String, String>();
    message.put("title", title);
    message.put("body", body);
    message.put("tag", id);
    message.putAll(target);
    var installed = new ArrayList<Map<String, Object>>();
    for (var device : store.query(store.collection("pushTokens").whereEqualTo("userId", user))) {
      if (!"webpush".equals(device.getString("kind"))) {
        installed.add(device.getData());
        continue;
      }
      if (!web.configured()) continue;
      try {
        var to = json.read(device.getString("token"), WebPushClient.Subscription.class);
        if (web.send(to, message) == WebPushClient.Result.GONE)
          await(device.getReference().delete());
      } catch (RuntimeException e) {
        LOG.warn("Web Push: falha no aparelho {}: {}", device.getId(), e.toString());
      }
    }
    if (installed.isEmpty() || !sender.available()) return;
    try {
      sender.send(
          id, map("userId", user, "title", title, "body", body, "deepLink", link), installed);
    } catch (RuntimeException e) {
      LOG.warn("Push: falha no aviso {}: {}", id, e.getClass().getSimpleName());
    }
  }
}
