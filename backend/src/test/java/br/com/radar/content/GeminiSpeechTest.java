package br.com.radar.content;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.fasterxml.jackson.databind.ObjectMapper;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;

class GeminiSpeechTest {
  /** Voz falsa: cada modelo responde com áudio ou com a falha marcada. */
  private static final class FakeSpeech extends GeminiSpeech {
    final List<String> calls = new ArrayList<>();
    final Map<String, String> failures;

    FakeSpeech(Map<String, String> failures) {
      super(new ObjectMapper(), "chave", "gemini-a", "gemini-b, gemini-a,gemini-c", "Charon");
      this.failures = failures;
    }

    @Override
    Pcm call(String name, String text) {
      calls.add(name);
      String failure = failures.get(name);
      if (failure != null) throw new GeminiClient.Failure(failure);
      return new Pcm(new byte[2], 24_000);
    }
  }

  @Test
  void triesTheNextVoiceWhenOneRefusesOrAnswersWithoutAudio() {
    var speech = new FakeSpeech(Map.of("gemini-a", "tts_http_429", "gemini-b", "tts_empty"));
    assertThat(speech.speak("Olá").data()).hasSize(2);
    assertThat(speech.calls).containsExactly("gemini-a", "gemini-b", "gemini-c");
  }

  @Test
  void failsOnlyWhenEveryVoiceFails() {
    var speech =
        new FakeSpeech(
            Map.of("gemini-a", "tts_http_429", "gemini-b", "tts_io", "gemini-c", "tts_http_503"));
    assertThatThrownBy(() -> speech.speak("Olá")).hasMessage("tts_http_503");
    assertThat(speech.retryAfter()).isZero();
  }

  @Test
  void waitsAsLongAsGeminiAsks() {
    assertThat(GeminiSpeech.pause("limit: 3 ... Please retry in 18.700137472s."))
        .isEqualTo(Duration.ofMillis(19_700));
    assertThat(GeminiSpeech.pause("{\"retryDelay\": \"7s\"}")).isEqualTo(Duration.ofSeconds(8));
    assertThat(GeminiSpeech.pause("")).isEqualTo(GeminiSpeech.DEFAULT_PAUSE);
    assertThat(
            GeminiSpeech.pause(
                "GenerateRequestsPerDayPerProjectPerModel-FreeTier. Please retry in 3s."))
        .isEqualTo(GeminiSpeech.DAILY_PAUSE);
  }
}
