package br.com.radar.content;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.ByteArrayOutputStream;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Base64;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.regex.Pattern;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

/**
 * Voz do Gemini (TTS): transforma um trecho do roteiro em PCM 16 bits mono. Quando o modelo
 * principal recusa (limite de pedidos) ou falha, tenta os reservas, que têm cota própria.
 */
@Component
public class GeminiSpeech {
  private static final Logger LOG = LoggerFactory.getLogger(GeminiSpeech.class);
  private static final Pattern RETRY_IN =
      Pattern.compile("(?:retry in |\"retryDelay\":\\s*\")(\\d+(?:\\.\\d+)?)s");

  /** Sem prazo na resposta do 429: a cota por minuto volta em até um minuto. */
  static final Duration DEFAULT_PAUSE = Duration.ofSeconds(60);

  /** Cota do dia esgotada: não adianta insistir por um bom tempo. */
  static final Duration DAILY_PAUSE = Duration.ofMinutes(30);

  private static final Pattern RATE = Pattern.compile("rate=(\\d{4,6})");
  static final String DIRECTION =
      "Narre em português do Brasil, como um locutor de rádio de notícias: voz clara, tom"
          + " sério e próximo, ritmo natural, sem pressa. Leia exatamente o texto abaixo.\n\n";

  /** Áudio cru: PCM little-endian 16 bits, mono. */
  public record Pcm(byte[] data, int sampleRate) {}

  private final HttpClient client =
      HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
  private final ObjectMapper json;
  private final String apiKey;
  private final String model;
  private final String voice;
  private final List<String> models;

  /** Até quando (nanoTime) cada modelo está de castigo por ter estourado a cota. */
  private final Map<String, Long> paused = new ConcurrentHashMap<>();

  public GeminiSpeech(
      ObjectMapper json,
      @Value("${radar.translation.gemini-key}") String apiKey,
      @Value("${radar.audio.tts-model}") String model,
      @Value("${radar.audio.tts-fallback-models:}") String fallbacks,
      @Value("${radar.audio.voice}") String voice) {
    this.json = json;
    this.apiKey = apiKey.strip();
    var all = new ArrayList<String>();
    for (String name : (model + "," + fallbacks).split(",")) {
      name = name.strip();
      if (name.isEmpty() || all.contains(name)) continue;
      if (!name.matches("gemini-[a-z0-9.-]+"))
        throw new IllegalArgumentException("Modelo de voz do Gemini inválido.");
      all.add(name);
    }
    if (all.isEmpty()) throw new IllegalArgumentException("GEMINI_TTS_MODEL inválido.");
    this.models = List.copyOf(all);
    if (!voice.matches("[A-Za-z]{2,30}"))
      throw new IllegalArgumentException("AUDIO_VOICE inválido.");
    this.model = model;
    this.voice = voice;
  }

  public boolean configured() {
    return !apiKey.isBlank();
  }

  /** Identifica modelo e voz: muda o hash do áudio quando um dos dois muda. */
  public String signature() {
    return model + "/" + voice;
  }

  /** Quanto falta para algum modelo voltar a aceitar pedidos (zero se já há um livre). */
  public Duration retryAfter() {
    long now = System.nanoTime();
    long wait = Long.MAX_VALUE;
    for (String name : models) {
      Long until = paused.get(name);
      wait = Math.min(wait, until == null ? 0 : Math.max(0, until - now));
    }
    return Duration.ofNanos(wait);
  }

  /** Narra com o primeiro modelo que aceitar. Falha só quando nenhum deles entregou o áudio. */
  public Pcm speak(String text) {
    if (!configured()) throw new GeminiClient.Failure("not_configured");
    GeminiClient.Failure last = null;
    for (String name : models) {
      Long until = paused.get(name);
      if (until != null && until - System.nanoTime() > 0) continue;
      try {
        return call(name, text);
      } catch (GeminiClient.Failure e) {
        if ("interrupted".equals(e.getMessage())) throw e;
        last = e;
      }
    }
    // Todos de castigo: o mesmo erro do limite de pedidos.
    throw last == null ? new GeminiClient.Failure("tts_http_429") : last;
  }

  /** Prazo que o Gemini pede num 429. */
  static Duration pause(String body) {
    if (body == null) return DEFAULT_PAUSE;
    if (body.contains("PerDay") || body.contains("requests per day")) return DAILY_PAUSE;
    var matcher = RETRY_IN.matcher(body);
    if (!matcher.find()) return DEFAULT_PAUSE;
    long millis = (long) (Double.parseDouble(matcher.group(1)) * 1000) + 1_000;
    return Duration.ofMillis(Math.min(millis, DAILY_PAUSE.toMillis()));
  }

  /** Uma chamada a um modelo. */
  Pcm call(String name, String text) {
    try {
      var body =
          Map.of(
              "contents",
              List.of(Map.of("parts", List.of(Map.of("text", DIRECTION + text)))),
              "generationConfig",
              Map.of(
                  "responseModalities",
                  List.of("AUDIO"),
                  "speechConfig",
                  Map.of(
                      "voiceConfig", Map.of("prebuiltVoiceConfig", Map.of("voiceName", voice)))));
      var request =
          HttpRequest.newBuilder(
                  URI.create(
                      "https://generativelanguage.googleapis.com/v1beta/models/"
                          + name
                          + ":generateContent"))
              .timeout(Duration.ofSeconds(150))
              .header("Content-Type", "application/json")
              .header("x-goog-api-key", apiKey)
              .POST(HttpRequest.BodyPublishers.ofString(json.writeValueAsString(body)))
              .build();
      var response = client.send(request, HttpResponse.BodyHandlers.ofString());
      if (response.statusCode() != 200) {
        if (response.statusCode() == 429) {
          Duration pause = pause(response.body());
          paused.put(name, System.nanoTime() + pause.toNanos());
          LOG.warn("Voz {}: limite de pedidos, pausa de {} s", name, pause.toSeconds());
        } else {
          LOG.warn("Voz {}: HTTP {}", name, response.statusCode());
        }
        throw new GeminiClient.Failure("tts_http_" + response.statusCode());
      }
      var answer = json.readTree(response.body());
      try {
        return parse(answer);
      } catch (GeminiClient.Failure e) {
        LOG.warn(
            "Voz {}: resposta sem áudio ({})",
            name,
            answer.path("candidates").path(0).path("finishReason").asText("?"));
        throw e;
      }
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new GeminiClient.Failure("interrupted");
    } catch (java.io.IOException e) {
      LOG.warn("Voz {}: {}", name, e.toString());
      throw new GeminiClient.Failure("tts_io");
    }
  }

  /** Junta as partes inlineData da resposta; a taxa vem do mimeType (audio/L16;rate=24000). */
  static Pcm parse(JsonNode response) {
    var out = new ByteArrayOutputStream();
    int rate = 24_000;
    for (var part : response.path("candidates").path(0).path("content").path("parts")) {
      var inline = part.path("inlineData");
      if (inline.isMissingNode() || !inline.has("data")) continue;
      var matcher = RATE.matcher(inline.path("mimeType").asText(""));
      if (matcher.find()) rate = Integer.parseInt(matcher.group(1));
      out.writeBytes(Base64.getDecoder().decode(inline.path("data").asText()));
    }
    if (out.size() < 2) throw new GeminiClient.Failure("tts_empty");
    return new Pcm(out.toByteArray(), rate);
  }
}
