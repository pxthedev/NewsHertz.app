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
          if (path.equals("/v3/customers")) {
            if (body.contains("\"cpfCnpj\":\"000\"")) {
              status = 400;
              reply =
                  "{\"errors\":[{\"code\":\"invalid_cpfCnpj\",\"description\":\"O CPF/CNPJ informado é inválido.\"}]}";
            } else reply = "{\"id\":\"cus_000001\"}";
          } else if (path.equals("/v3/subscriptions")) reply = "{\"id\":\"sub_000001\"}";
          else if (path.endsWith("/payments"))
            reply =
                "{\"data\":[{\"dueDate\":\"2027-01-18\",\"invoiceUrl\":\"https://www.asaas.com/i/2\"},"
                    + "{\"dueDate\":\"2026-12-18\",\"invoiceUrl\":\"https://www.asaas.com/i/1\"}]}";
          else reply = "{\"id\":\"sub_000001\",\"externalReference\":\"conta-123\"}";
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

  @Test
  void talksToTheApiWithTheKeyAndReadsTheAnswers() {
    assertThat(client.createCustomer("Ana Teste", "ana@teste.com", "52998224725", "conta-123"))
        .isEqualTo("cus_000001");
    assertThat(
            client.createSubscription(
                "cus_000001",
                "PIX",
                new BigDecimal("12.90"),
                LocalDate.parse("2026-12-18"),
                "NewsHertz Pro (mensal)",
                "conta-123"))
        .isEqualTo("sub_000001");
    // A fatura mais antiga em aberto vem primeiro.
    assertThat(client.pendingInvoiceUrl("sub_000001")).isEqualTo("https://www.asaas.com/i/1");
    assertThat(client.subscriptionReference("sub_000001")).isEqualTo("conta-123");
    client.cancelSubscription("sub_000001");

    assertThat(requests).allMatch(r -> r.contains("key=chave-teste ua=NewsHertz-API"));
    assertThat(requests.get(1))
        .startsWith("POST /v3/subscriptions")
        .contains(
            "\"cycle\":\"MONTHLY\"", "\"value\":12.90", "\"externalReference\":\"conta-123\"");
    assertThat(requests.get(2))
        .startsWith("GET /v3/subscriptions/sub_000001/payments?status=PENDING");
    assertThat(requests.get(4)).startsWith("DELETE /v3/subscriptions/sub_000001");
  }

  @Test
  void passesOnTheReasonAsaasGives() {
    assertThatThrownBy(() -> client.createCustomer("Ana Teste", "ana@teste.com", "000", "c"))
        .isInstanceOfSatisfying(
            AsaasApi.Failure.class,
            e -> {
              assertThat(e.status).isEqualTo(400);
              assertThat(e.getMessage()).isEqualTo("O CPF/CNPJ informado é inválido.");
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
