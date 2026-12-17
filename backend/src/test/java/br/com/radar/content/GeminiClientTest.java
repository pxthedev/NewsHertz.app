package br.com.radar.content;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.fasterxml.jackson.databind.ObjectMapper;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpHeaders;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import javax.net.ssl.SSLSession;
import org.junit.jupiter.api.Test;

class GeminiClientTest {
  private static final String OK =
      "{\"candidates\":[{\"finishReason\":\"STOP\",\"content\":{\"parts\":[{\"text\":\"{\\\"r\\\":\\\"ok\\\"}\"}]}}]}";

  /** Gemini falso: devolve os status na ordem e anota qual modelo foi chamado. */
  static class Scripted extends GeminiClient {
    final Deque<Integer> statuses;
    final List<String> models = new ArrayList<>();

    Scripted(String fallback, Integer... statuses) {
      super(new ObjectMapper(), "chave", "gemini-3.5-flash-lite", fallback);
      this.statuses = new ArrayDeque<>(List.of(statuses));
    }

    @Override
    void pause(long millis) {}

    @Override
    HttpResponse<String> post(URI target, String body, Duration timeout) {
      String path = target.getPath();
      models.add(path.substring(path.lastIndexOf('/') + 1, path.indexOf(':')));
      int status = statuses.isEmpty() ? 200 : statuses.removeFirst();
      return new Fake(status, status == 200 ? OK : "{}");
    }
  }

  private static final Map<String, Object> SCHEMA = Map.of("type", "object");

  @Test
  void triesTheFallbackModelWhenThePrimaryIsOverloaded() {
    var gemini = new Scripted("gemini-3.1-flash-lite", 503, 200);

    assertThat(gemini.generate("r", Map.of(), SCHEMA).path("r").asText()).isEqualTo("ok");
    assertThat(gemini.models).containsExactly("gemini-3.5-flash-lite", "gemini-3.1-flash-lite");
  }

  @Test
  void goesBackToThePrimaryAfterTheFallbackFails() {
    var gemini = new Scripted("gemini-3.1-flash-lite", 503, 429, 200);

    assertThat(gemini.generate("r", Map.of(), SCHEMA).path("r").asText()).isEqualTo("ok");
    assertThat(gemini.models)
        .containsExactly(
            "gemini-3.5-flash-lite", "gemini-3.1-flash-lite", "gemini-3.5-flash-lite");
  }

  @Test
  void retriesThePrimaryWhenThereIsNoFallback() {
    var gemini = new Scripted("", 503, 200);

    assertThat(gemini.generate("r", Map.of(), SCHEMA).path("r").asText()).isEqualTo("ok");
    assertThat(gemini.models).containsExactly("gemini-3.5-flash-lite", "gemini-3.5-flash-lite");
  }

  @Test
  void givesUpAfterThreeOverloadsAndDoesNotRetryBadRequests() {
    var overloaded = new Scripted("gemini-3.1-flash-lite", 503, 503, 503, 200);
    assertThatThrownBy(() -> overloaded.generate("r", Map.of(), SCHEMA))
        .hasMessage("http_503");
    assertThat(overloaded.models).hasSize(3);

    var invalid = new Scripted("gemini-3.1-flash-lite", 400, 200);
    assertThatThrownBy(() -> invalid.generate("r", Map.of(), SCHEMA)).hasMessage("http_400");
    assertThat(invalid.models).hasSize(1);
  }

  private record Fake(int statusCode, String body) implements HttpResponse<String> {
    @Override
    public HttpRequest request() {
      return null;
    }

    @Override
    public Optional<HttpResponse<String>> previousResponse() {
      return Optional.empty();
    }

    @Override
    public HttpHeaders headers() {
      return HttpHeaders.of(Map.of(), (a, b) -> true);
    }

    @Override
    public Optional<SSLSession> sslSession() {
      return Optional.empty();
    }

    @Override
    public URI uri() {
      return null;
    }

    @Override
    public HttpClient.Version version() {
      return HttpClient.Version.HTTP_1_1;
    }
  }
}
