package br.com.radar.content;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.fasterxml.jackson.databind.ObjectMapper;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.Base64;
import org.junit.jupiter.api.Test;

class ArticleAudioTest {
  @Test
  void wrapsPcmInAValidWavHeader() {
    byte[] pcm = new byte[48_000];
    byte[] wav = ArticleAudio.wav(pcm, 24_000);
    var header = ByteBuffer.wrap(wav).order(ByteOrder.LITTLE_ENDIAN);
    assertThat(new String(wav, 0, 4, StandardCharsets.US_ASCII)).isEqualTo("RIFF");
    assertThat(header.getInt(4)).isEqualTo(36 + pcm.length);
    assertThat(new String(wav, 8, 8, StandardCharsets.US_ASCII)).isEqualTo("WAVEfmt ");
    assertThat(header.getShort(20)).isEqualTo((short) 1); // PCM
    assertThat(header.getShort(22)).isEqualTo((short) 1); // mono
    assertThat(header.getInt(24)).isEqualTo(24_000);
    assertThat(header.getShort(34)).isEqualTo((short) 16);
    assertThat(header.getInt(40)).isEqualTo(pcm.length);
    assertThat(wav).hasSize(44 + pcm.length);
  }

  @Test
  void splitsTheScriptByParagraphAndSentenceWithinTheLimit() {
    String longParagraph = "Frase com várias palavras para encher o bloco. ".repeat(60);
    String script =
        "Abertura curta.\n\n" + longParagraph + "\n\nVocê ouviu esta notícia no NewsHertz.";
    var chunks = ArticleAudio.chunks(script, 400);
    assertThat(chunks).allSatisfy(chunk -> assertThat(chunk.length()).isLessThanOrEqualTo(400));
    assertThat(String.join(" ", chunks).replaceAll("\\s+", " "))
        .isEqualTo(script.replaceAll("\\s+", " ").strip());
    assertThat(chunks.get(chunks.size() - 1)).endsWith("NewsHertz.");
    assertThat(ArticleAudio.chunks("palavra".repeat(100), 120))
        .allSatisfy(chunk -> assertThat(chunk.length()).isLessThanOrEqualTo(120));
  }

  @Test
  void removesMarkupTheVoiceWouldReadAloud() {
    assertThat(ArticleAudio.clean("**Nvidia** anuncia\n- fábrica em https://x.com/a\n\n\n\nFim."))
        .isEqualTo("Nvidia anuncia\nfábrica em \n\nFim.");
  }

  @Test
  void readsPcmAndSampleRateFromTheTtsResponse() throws Exception {
    String data = Base64.getEncoder().encodeToString(new byte[] {1, 2, 3, 4});
    var response =
        new ObjectMapper()
            .readTree(
                """
                {"candidates":[{"content":{"parts":[
                  {"inlineData":{"mimeType":"audio/L16;codec=pcm;rate=16000","data":"%s"}},
                  {"inlineData":{"mimeType":"audio/L16;codec=pcm;rate=16000","data":"%s"}}
                ]}}]}
                """
                    .formatted(data, data));
    var pcm = GeminiSpeech.parse(response);
    assertThat(pcm.sampleRate()).isEqualTo(16_000);
    assertThat(pcm.data()).containsExactly(1, 2, 3, 4, 1, 2, 3, 4);
    assertThatThrownBy(() -> GeminiSpeech.parse(new ObjectMapper().readTree("{}")))
        .isInstanceOf(GeminiClient.Failure.class);
  }

  @Test
  void acceptsOnlyTextAboutTheSameStory() {
    String title = "Nvidia anuncia fábrica de chips no Brasil";
    assertThat(
            ArticleAudio.related(
                title, "A NVIDIA confirmou a fabrica de chips que vai construir no Brasil."))
        .isTrue();
    assertThat(ArticleAudio.related(title, "Receita de bolo de cenoura com cobertura.")).isFalse();
  }

  @Test
  void theScriptRulesAskForTheWholeStoryNotASummary() {
    assertThat(ArticleAudio.RULES).contains("NARRAÇÃO INTEGRAL", "Não resuma");
  }
}
