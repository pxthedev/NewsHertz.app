package br.com.radar.delivery;

import java.util.Map;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/v1/push")
public class WebPushController {
  private final WebPushClient client;

  public WebPushController(WebPushClient client) {
    this.client = client;
  }

  /** Chave pública VAPID para o PWA se inscrever; vazia com o Web Push desligado. */
  @GetMapping("/web-key")
  Map<String, String> key() {
    return Map.of("publicKey", client.publicKey());
  }
}
