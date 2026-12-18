package br.com.radar.billing;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.math.BigDecimal;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

/** O cliente contra um servidor HTTP local que imita a API v3 da Asaas. */
class AsaasClientTest {
  private HttpServer server;
  private final List<String> requests = new ArrayList<>();
  private AsaasClient client;

  @BeforeEach
  void start() throws IOException {
    server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    server.createContext(
        "/v3",
        exchange -> {
          String body =
              new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8);
          requests.add(
              exchange.getRequestMethod()
                  + " "
                  + exchange.getRequestURI()
                  + " key="
                  + exchange.getRequestHeaders().getFirst("access_token")
                  + " ua="
                  + exchange.getRequestHeaders().getFirst("User-Agent")
                  + " "
                  + body);
          String path = exchange.getRequestURI().getPath();
          int status = 200;
          String reply;
          if (path.equals("/v3/checkouts")) {
            if (body.contains("\"externalReference\":\"bloqueada\"")) {
              status = 400;
              reply =
                  "{\"errors\":[{\"code\":\"invalid_object\",\"description\":\"A criação do checkout está desabilitada.\"}]}";
            } else
              reply =
                  "{\"id\":\"chk-1\",\"link\":\"https://www.asaas.com/checkoutSession/show/chk-1\"}";
          } else if (path.endsWith("/sub_404")) {
            status = 404;
            reply = "{}";
          } else
            reply =
                "{\"id\":\"sub_000001\",\"externalReference\":null,\"checkoutSession\":\"chk-1\"}";
          byte[] bytes = reply.getBytes(StandardCharsets.UTF_8);
          exchange.getResponseHeaders().add("Content-Type", "application/json");
          exchange.sendResponseHeaders(status, bytes.length);
          exchange.getResponseBody().write(bytes);
          exchange.close();
        });
    server.start();
    client =
        new AsaasClient(
            new ObjectMapper(),
            "chave-teste",
            "http://127.0.0.1:" + server.getAddress().getPort() + "/v3/");
  }

  @AfterEach
  void stop() {
    server.stop(0);
  }

  private static AsaasApi.CheckoutRequest request(String reference) {
    return new AsaasApi.CheckoutRequest(
        "NewsHertz Pro",
        "NewsHertz Pro (mensal)",
        new BigDecimal("12.90"),
        LocalDate.parse("2026-12-18"),
        60,
        "https://site/pro/?pago=1",
        "https://site/pro/",
        reference);
  }

  @Test
  void talksToTheApiWithTheKeyAndReadsTheAnswers() {
    assertThat(client.createCheckout(request("conta-123")))
        .isEqualTo(
            new AsaasApi.CheckoutLink("chk-1", "https://www.asaas.com/checkoutSession/show/chk-1"));
    assertThat(client.subscription("sub_000001"))
        .isEqualTo(new AsaasApi.SubscriptionInfo(null, "chk-1"));
    assertThat(client.subscription("sub_404")).isNull();
    client.cancelSubscription("sub_000001");

    assertThat(requests).allMatch(r -> r.contains("key=chave-teste ua=NewsHertz-API"));
    assertThat(requests.get(0))
        .startsWith("POST /v3/checkouts")
        .contains(
            "\"billingTypes\":[\"CREDIT_CARD\"]",
            "\"chargeTypes\":[\"RECURRENT\"]",
            "\"minutesToExpire\":60",
            "\"externalReference\":\"conta-123\"",
            "\"successUrl\":\"https://site/pro/?pago=1\"",
            "\"value\":12.90",
            "\"imageBase64\":\"iVBOR",
            "\"cycle\":\"MONTHLY\"",
            "\"nextDueDate\":\"2026-12-18\"")
        .doesNotContain("cpfCnpj", "customer");
    assertThat(requests.get(1)).startsWith("GET /v3/subscriptions/sub_000001");
    assertThat(requests.get(3)).startsWith("DELETE /v3/subscriptions/sub_000001");
  }

  @Test
  void passesOnTheReasonAsaasGives() {
    assertThatThrownBy(() -> client.createCheckout(request("bloqueada")))
        .isInstanceOfSatisfying(
            AsaasApi.Failure.class,
            e -> {
              assertThat(e.status).isEqualTo(400);
              assertThat(e.getMessage()).isEqualTo("A criação do checkout está desabilitada.");
            });
  }

  @Test
  void refusesToCallWithoutKey() {
    var off = new AsaasClient(new ObjectMapper(), " ", "http://127.0.0.1:1/v3");
    assertThat(off.configured()).isFalse();
    assertThatThrownBy(() -> off.cancelSubscription("x")).isInstanceOf(AsaasApi.Failure.class);
    assertThat(requests).isEmpty();
  }
}
