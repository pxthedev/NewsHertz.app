package br.com.radar.billing;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

/**
 * Cliente HTTP da API v3 da Asaas. Ativo quando ASAAS_API_KEY está definida; ASAAS_API_URL escolhe
 * produção (padrão) ou sandbox (https://api-sandbox.asaas.com/v3).
 */
@Component
public class AsaasClient implements AsaasApi {
  /** Imagem do item no Checkout (a Asaas exige uma): o ícone do app. */
  private static final String ICON = loadIcon();

  private final HttpClient client =
      HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
  private final ObjectMapper json;
  private final String apiKey;
  private final String baseUrl;

  public AsaasClient(
      ObjectMapper json,
      @Value("${radar.asaas.api-key:}") String apiKey,
      @Value("${radar.asaas.api-url:https://api.asaas.com/v3}") String baseUrl) {
    this.json = json;
    this.apiKey = apiKey.strip();
    this.baseUrl = baseUrl.strip().replaceAll("/+$", "");
  }

  @Override
  public boolean configured() {
    return !apiKey.isBlank();
  }

  @Override
  public CheckoutLink createCheckout(CheckoutRequest request) {
    var item = new LinkedHashMap<String, Object>();
    item.put("name", request.name());
    item.put("description", request.description());
    item.put("quantity", 1);
    item.put("value", request.value());
    item.put("imageBase64", ICON);
    var subscription = new LinkedHashMap<String, Object>();
    subscription.put("cycle", "MONTHLY");
    subscription.put("nextDueDate", request.nextDueDate().toString());
    var body = new LinkedHashMap<String, Object>();
    body.put("billingTypes", List.of("CREDIT_CARD"));
    body.put("chargeTypes", List.of("RECURRENT"));
    body.put("minutesToExpire", request.minutesToExpire());
    body.put("externalReference", request.externalReference());
    body.put(
        "callback", Map.of("successUrl", request.successUrl(), "cancelUrl", request.cancelUrl()));
    body.put("items", List.of(item));
    body.put("subscription", subscription);
    var result = send("POST", "/checkouts", body);
    String id = result.path("id").asText("");
    String link = result.path("link").asText("");
    if (id.isBlank()) throw new Failure(502, "asaas_no_checkout");
    // A documentação também monta o link a partir do id, quando a resposta não traz.
    if (!link.startsWith("https://"))
      link = "https://asaas.com/checkoutSession/show?id=" + encode(id);
    return new CheckoutLink(id, link);
  }

  @Override
  public SubscriptionInfo subscription(String subscription) {
    try {
      var result = send("GET", "/subscriptions/" + encode(subscription), null);
      return new SubscriptionInfo(
          textOrNull(result, "externalReference"), textOrNull(result, "checkoutSession"));
    } catch (Failure e) {
      if (e.status == 404) return null;
      throw e;
    }
  }

  @Override
  public void cancelSubscription(String subscription) {
    send("DELETE", "/subscriptions/" + encode(subscription), null);
  }

  private JsonNode send(String method, String path, Map<String, Object> body) {
    if (!configured()) throw new Failure(503, "not_configured");
    try {
      var request =
          HttpRequest.newBuilder(URI.create(baseUrl + path))
              .timeout(Duration.ofSeconds(20))
              .header("access_token", apiKey)
              .header("User-Agent", "NewsHertz-API")
              .header("Accept", "application/json");
      if (body == null) request.method(method, HttpRequest.BodyPublishers.noBody());
      else
        request
            .header("Content-Type", "application/json")
            .method(method, HttpRequest.BodyPublishers.ofString(json.writeValueAsString(body)));
      var response = client.send(request.build(), HttpResponse.BodyHandlers.ofString());
      JsonNode result =
          response.body() == null || response.body().isBlank()
              ? json.createObjectNode()
              : json.readTree(response.body());
      if (response.statusCode() / 100 != 2) {
        // A Asaas explica o erro em errors[0].description (ex.: CPF inválido).
        String reason = result.path("errors").path(0).path("description").asText("");
        throw new Failure(
            response.statusCode(),
            reason.isBlank() ? "asaas_http_" + response.statusCode() : reason);
      }
      return result;
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new Failure(503, "interrupted");
    } catch (java.io.IOException e) {
      throw new Failure(503, "asaas_io");
    }
  }

  private static String textOrNull(JsonNode node, String field) {
    var value = node.path(field);
    return value.isTextual() && !value.asText().isBlank() ? value.asText() : null;
  }

  private static String loadIcon() {
    try (var in = AsaasClient.class.getResourceAsStream("/share/app-icon.png")) {
      return in == null ? "" : Base64.getEncoder().encodeToString(in.readAllBytes());
    } catch (java.io.IOException e) {
      return "";
    }
  }

  private static String encode(String value) {
    return URLEncoder.encode(value, StandardCharsets.UTF_8);
  }
}
