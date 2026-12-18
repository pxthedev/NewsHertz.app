package br.com.radar.billing;

import br.com.radar.common.ApiException;
import com.fasterxml.jackson.databind.JsonNode;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.Map;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/v1")
public class ProBillingController {
  private final ProBilling billing;
  private final String webhookToken;

  public ProBillingController(
      ProBilling billing, @Value("${radar.asaas.webhook-token:}") String webhookToken) {
    this.billing = billing;
    this.webhookToken = webhookToken.strip();
  }

  /** Chamado pela página /pro/ do site (sem login): devolve {@code {url}} da fatura na Asaas. */
  @PostMapping("/pro/checkout")
  Map<String, String> checkout(@RequestBody ProBilling.Checkout body) {
    return billing.checkout(body);
  }

  /**
   * Webhook da Asaas. A Asaas manda o token configurado no painel no cabeçalho {@code
   * asaas-access-token}; sem token configurado no servidor, o webhook fica desligado.
   */
  @PostMapping("/asaas/webhook")
  Map<String, Boolean> webhook(
      @RequestHeader(value = "asaas-access-token", required = false) String token,
      @RequestBody JsonNode event) {
    if (webhookToken.isEmpty() || token == null || !same(token.strip(), webhookToken))
      throw ApiException.unauthorized();
    billing.webhook(event);
    return Map.of("received", true);
  }

  /** Cancela a renovação do Pro; o período já pago continua valendo. */
  @DeleteMapping("/me/pro")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void cancel(@AuthenticationPrincipal Jwt jwt) {
    billing.cancel(jwt.getSubject());
  }

  private static boolean same(String a, String b) {
    return MessageDigest.isEqual(
        a.getBytes(StandardCharsets.UTF_8), b.getBytes(StandardCharsets.UTF_8));
  }
}
