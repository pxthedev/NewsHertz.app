package br.com.radar.content;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.net.http.HttpTimeoutException;
import java.time.Duration;
import java.util.List;
import java.util.Map;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

/**
 * Cliente mínimo do Gemini com saída JSON estruturada, compartilhado por tradução, resumo, roteiro
 * do áudio e bate-papo do Bip. Quando o modelo está sobrecarregado (429, 5xx ou falha de rede),
 * tenta o modelo reserva e, por fim, o principal de novo.
 */
@Component
public class GeminiClient {
  private static final Logger LOG = LoggerFactory.getLogger(GeminiClient.class);

  /** Falha ao gerar conteúdo; quem chama decide se propaga ou usa um fallback. */
  public static class Failure extends RuntimeException {
    public Failure(String message) {
      super(message, null, false, false);
    }
  }

  private final HttpClient client =
      HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
  private final ObjectMapper json;
  private final String apiKey;
  private final URI endpoint;

  /** Modelo reserva para quando o principal está sobrecarregado; null = só o principal. */
  private final URI fallback;

  public GeminiClient(ObjectMapper json, String apiKey, String model) {
    this(json, apiKey, model, "");
  }

  @Autowired
  public GeminiClient(
      ObjectMapper json,
      @Value("${radar.translation.gemini-key}") String apiKey,
      @Value("${radar.translation.gemini-model}") String model,
      @Value("${radar.translation.gemini-fallback-model:}") String fallbackModel) {
    this.json = json;
    this.apiKey = apiKey.strip();
    this.endpoint = endpoint(model, "GEMINI_TRANSLATION_MODEL");
    String reserve = fallbackModel == null ? "" : fallbackModel.strip();
    this.fallback =
        reserve.isEmpty() || reserve.equals(model)
            ? null
            : endpoint(reserve, "GEMINI_FALLBACK_MODEL");
  }

  private static URI endpoint(String model, String variable) {
    if (!model.matches("gemini-[a-z0-9.-]+")) {
      throw new IllegalArgumentException(variable + " inválido.");
    }
    return URI.create(
        "https://generativelanguage.googleapis.com/v1beta/models/" + model + ":generateContent");
  }

  public boolean configured() {
    return !apiKey.isBlank();
  }

  public JsonNode generate(String instructions, Object input, Map<String, Object> schema) {
    return generate(instructions, input, schema, Duration.ofSeconds(20));
  }

  public JsonNode generate(
      String instructions, Object input, Map<String, Object> schema, Duration timeout) {
    return generate(instructions, input, schema, timeout, Thinking.MINIMAL);
  }

  /**
   * Quanto o modelo raciocina antes de responder: mais raciocínio, mais qualidade e mais espera.
   */
  public enum Thinking {
    MINIMAL,
    LOW,
    MEDIUM
  }

  public JsonNode generate(
      String instructions,
      Object input,
      Map<String, Object> schema,
      Duration timeout,
      Thinking thinking) {
    if (!configured()) throw new Failure("not_configured");
    try {
      return send(
          instructions,
          List.of(Map.of("text", json.writeValueAsString(input))),
          schema,
          timeout,
          thinking);
    } catch (com.fasterxml.jackson.core.JsonProcessingException e) {
      throw new Failure("io");
    }
  }

  /** Como {@link #generate}, com uma imagem junto do texto (Gemini lê a imagem). */
  public JsonNode generateWithImage(
      String instructions,
      String text,
      byte[] image,
      String mimeType,
      Map<String, Object> schema,
      Duration timeout) {
    if (!configured()) throw new Failure("not_configured");
    return send(
        instructions,
        List.of(
            Map.of("text", text),
            Map.of(
                "inline_data",
                Map.of(
                    "mime_type",
                    mimeType,
                    "data",
                    java.util.Base64.getEncoder().encodeToString(image)))),
        schema,
        timeout,
        Thinking.MINIMAL);
  }

  /** Pausas antes da 2ª e da 3ª tentativa. */
  static final long[] PAUSES_MS = {400, 1500};

  /** Sobrecarga ou falha de passagem: vale tentar de novo. Tempo esgotado não (já esperou). */
  static boolean transientFailure(String reason) {
    return reason.equals("io") || reason.equals("http_429") || reason.startsWith("http_5");
  }

  private JsonNode send(
      String instructions,
      List<Map<String, Object>> contentParts,
      Map<String, Object> schema,
      Duration timeout,
      Thinking thinking) {
    var plan =
        fallback == null ? List.of(endpoint, endpoint) : List.of(endpoint, fallback, endpoint);
    Failure last = null;
    for (int i = 0; i < plan.size(); i++) {
      if (i > 0) pause(PAUSES_MS[i - 1]);
      try {
        return sendTo(plan.get(i), instructions, contentParts, schema, timeout, thinking);
      } catch (Failure e) {
        if (!transientFailure(String.valueOf(e.getMessage()))) throw e;
        last = e;
      }
    }
    throw last;
  }

  void pause(long millis) {
    try {
      Thread.sleep(millis);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new Failure("interrupted");
    }
  }

  /** Uma chamada HTTP; separada para os testes simularem as respostas do Gemini. */
  HttpResponse<String> post(URI target, String body, Duration timeout)
      throws java.io.IOException, InterruptedException {
    var request =
        HttpRequest.newBuilder(target)
            .timeout(timeout)
            .header("Content-Type", "application/json")
            .header("x-goog-api-key", apiKey)
            .POST(HttpRequest.BodyPublishers.ofString(body))
            .build();
    return client.send(request, HttpResponse.BodyHandlers.ofString());
  }

  private JsonNode sendTo(
      URI target,
      String instructions,
      List<Map<String, Object>> contentParts,
      Map<String, Object> schema,
      Duration timeout,
      Thinking thinking) {
    try {
      var requestBody =
          Map.of(
              "systemInstruction", parts(instructions),
              "contents", List.of(Map.of("parts", contentParts)),
              "generationConfig",
                  Map.of(
                      "responseMimeType",
                      "application/json",
                      "responseJsonSchema",
                      schema,
                      "thinkingConfig",
                      Map.of("thinkingLevel", thinking.name())));
      var response = post(target, json.writeValueAsString(requestBody), timeout);
      if (response.statusCode() != 200) {
        LOG.warn("Gemini returned HTTP {} ({})", response.statusCode(), model(target));
        throw new Failure("http_" + response.statusCode());
      }
      var candidate = json.readTree(response.body()).path("candidates").path(0);
      if (!"STOP".equals(candidate.path("finishReason").asText()))
        throw new Failure("finish_" + candidate.path("finishReason").asText());
      var output = new StringBuilder();
      for (var part : candidate.path("content").path("parts")) {
        if (!part.path("thought").asBoolean()) output.append(part.path("text").asText());
      }
      var parsed = json.readTree(output.toString());
      if (parsed == null || !parsed.isObject()) throw new Failure("invalid_json");
      return parsed;
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new Failure("interrupted");
    } catch (HttpTimeoutException e) {
      throw new Failure("timeout");
    } catch (java.io.IOException e) {
      throw new Failure("io");
    }
  }

  private static String model(URI target) {
    String path = target.getPath();
    return path.substring(path.lastIndexOf('/') + 1, path.indexOf(':', path.lastIndexOf('/')));
  }

  private static Map<String, Object> parts(String text) {
    return Map.of("parts", List.of(Map.of("text", text)));
  }
}
