package br.com.radar.billing;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.math.BigDecimal;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.LocalDate;
import java.util.LinkedHashMap;
import java.util.Map;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

/**
 * Cliente HTTP da API v3 da Asaas. Ativo quando ASAAS_API_KEY está definida; ASAAS_API_URL escolhe
 * produção (padrão) ou sandbox (https://api-sandbox.asaas.com/v3).
 */
@Component
public class AsaasClient implements AsaasApi {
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
  public String createCustomer(
      String name, String email, String cpfCnpj, String externalReference) {
    var body = new LinkedHashMap<String, Object>();
    body.put("name", name);
    body.put("email", email);
    body.put("cpfCnpj", cpfCnpj);
    body.put("externalReference", externalReference);
    return send("POST", "/customers", body).path("id").asText();
  }

  @Override
  public String createSubscription(
      String customer,
      String billingType,
      BigDecimal value,
      LocalDate nextDueDate,
      String description,
      String externalReference) {
    var body = new LinkedHashMap<String, Object>();
    body.put("customer", customer);
    body.put("billingType", billingType);
    body.put("value", value);
    body.put("nextDueDate", nextDueDate.toString());
    body.put("cycle", "MONTHLY");
    body.put("description", description);
    body.put("externalReference", externalReference);
    return send("POST", "/subscriptions", body).path("id").asText();
  }

  @Override
  public String pendingInvoiceUrl(String subscription) {
    var page =
        send("GET", "/subscriptions/" + encode(subscription) + "/payments?status=PENDING", null);
    String url = null;
    String due = null;
    for (var payment : page.path("data")) {
      String date = payment.path("dueDate").asText("");
      String link = payment.path("invoiceUrl").asText("");
      if (link.startsWith("https://") && (due == null || date.compareTo(due) < 0)) {
        due = date;
        url = link;
      }
    }
    return url;
  }

  @Override
  public String subscriptionReference(String subscription) {
    var reference =
        send("GET", "/subscriptions/" + encode(subscription), null).path("externalReference");
    return reference.isTextual() ? reference.asText() : null;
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

  private static String encode(String value) {
    return URLEncoder.encode(value, StandardCharsets.UTF_8);
  }
}
