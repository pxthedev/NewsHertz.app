package br.com.radar.content;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.ByteArrayOutputStream;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.Base64;
import java.util.List;
import java.util.Map;
import java.util.regex.Pattern;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

/** Voz do Gemini (TTS): transforma um trecho do roteiro em PCM 16 bits mono. */
@Component
public class GeminiSpeech {
  private static final Logger LOG = LoggerFactory.getLogger(GeminiSpeech.class);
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
  private final URI endpoint;

  public GeminiSpeech(
      ObjectMapper json,
      @Value("${radar.translation.gemini-key}") String apiKey,
      @Value("${radar.audio.tts-model}") String model,
      @Value("${radar.audio.voice}") String voice) {
    this.json = json;
    this.apiKey = apiKey.strip();
    if (!model.matches("gemini-[a-z0-9.-]+"))
      throw new IllegalArgumentException("GEMINI_TTS_MODEL inválido.");
    if (!voice.matches("[A-Za-z]{2,30}"))
      throw new IllegalArgumentException("AUDIO_VOICE inválido.");
    this.model = model;
    this.voice = voice;
    this.endpoint =
        URI.create(
            "https://generativelanguage.googleapis.com/v1beta/models/"
                + model
                + ":generateContent");
  }

  public boolean configured() {
    return !apiKey.isBlank();
  }

  /** Identifica modelo e voz: muda o hash do áudio quando um dos dois muda. */
  public String signature() {
    return model + "/" + voice;
  }

  public Pcm speak(String text) {
    if (!configured()) throw new GeminiClient.Failure("not_configured");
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
          HttpRequest.newBuilder(endpoint)
              .timeout(Duration.ofSeconds(150))
              .header("Content-Type", "application/json")
              .header("x-goog-api-key", apiKey)
              .POST(HttpRequest.BodyPublishers.ofString(json.writeValueAsString(body)))
              .build();
      var response = client.send(request, HttpResponse.BodyHandlers.ofString());
      if (response.statusCode() != 200) {
        LOG.warn("Gemini TTS returned HTTP {}", response.statusCode());
        throw new GeminiClient.Failure("tts_http_" + response.statusCode());
      }
      return parse(json.readTree(response.body()));
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new GeminiClient.Failure("interrupted");
    } catch (java.io.IOException e) {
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
