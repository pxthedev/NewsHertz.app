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

  private static final ObjectMapper JSON = new ObjectMapper();

  private static ContentModels.Article article() {
    return SharePanelTest.article("A Nvidia anuncia fábrica no Brasil", "chips", null, true);
  }

  @Test
  void narratesTheBlocksInParallelAndKeepsTheirOrder() {
    var writer = org.mockito.Mockito.mock(GeminiClient.class);
    var speech = org.mockito.Mockito.mock(GeminiSpeech.class);
    var active = new java.util.concurrent.atomic.AtomicInteger();
    var peak = new java.util.concurrent.atomic.AtomicInteger();
    org.mockito.Mockito.when(
            writer.generate(
                org.mockito.ArgumentMatchers.anyString(),
                org.mockito.ArgumentMatchers.any(),
                org.mockito.ArgumentMatchers.anyMap(),
                org.mockito.ArgumentMatchers.any()))
        .thenAnswer(
            call ->
                JSON.valueToTree(
                    java.util.Map.of(
                        "script", ((java.util.Map<?, ?>) call.getArgument(1)).get("text"))));
    org.mockito.Mockito.when(speech.speak(org.mockito.ArgumentMatchers.anyString()))
        .thenAnswer(
            call -> {
              peak.accumulateAndGet(active.incrementAndGet(), Math::max);
              Thread.sleep(300);
              active.decrementAndGet();
              // O "áudio" de cada bloco é o número dele, para conferir a ordem.
              String text = call.getArgument(0);
              byte mark = (byte) text.charAt(text.indexOf('#') + 1);
              return new GeminiSpeech.Pcm(new byte[] {mark, mark}, 8_000);
            });
    var audio = new ArticleAudio(null, writer, speech, null, Runnable::run, 1, 4);
    var blocks = java.util.List.of("#1 a", "#2 b", "#3 c", "#4 d");

    long started = System.nanoTime();
    var parts = audio.narrate(article(), blocks);
    long millis = (System.nanoTime() - started) / 1_000_000;

    // Quatro blocos de 300 ms ao mesmo tempo: bem menos que os 1,2 s em fila.
    assertThat(peak.get()).isEqualTo(4);
    assertThat(millis).isLessThan(1_000);
    assertThat(parts).extracting(part -> (char) part.pcm()[0]).containsExactly('1', '2', '3', '4');
    // Cada pedido diz qual parte é, para só a primeira apresentar e só a última encerrar.
    var input = org.mockito.ArgumentCaptor.forClass(Object.class);
    org.mockito.Mockito.verify(writer, org.mockito.Mockito.times(4))
        .generate(
            org.mockito.ArgumentMatchers.anyString(),
            input.capture(),
            org.mockito.ArgumentMatchers.anyMap(),
            org.mockito.ArgumentMatchers.any());
    assertThat(input.getAllValues())
        .extracting(value -> (Object) ((java.util.Map<?, ?>) value).get("part"))
        .containsExactlyInAnyOrder("1 de 4", "2 de 4", "3 de 4", "4 de 4");
  }

  @Test
  void splitsALongScriptIntoChunksOfSimilarSize() {
    String script = "Uma frase de tamanho médio para o teste do áudio. ".repeat(38).strip();
    var chunks = ArticleAudio.balancedChunks(script, ArticleAudio.MAX_CHUNK);
    assertThat(chunks).hasSize(2);
    assertThat(chunks)
        .allSatisfy(
            chunk -> assertThat(chunk.length()).isBetween(script.length() / 3, script.length()));
    assertThat(String.join(" ", chunks).replaceAll("\\s+", " ")).isEqualTo(script);
    assertThat(ArticleAudio.balancedChunks("Curto.", ArticleAudio.MAX_CHUNK))
        .containsExactly("Curto.");
  }

  @Test
  void theChunksOfOneBlockAreVoicedAtTheSameTime() {
    var writer = org.mockito.Mockito.mock(GeminiClient.class);
    var speech = org.mockito.Mockito.mock(GeminiSpeech.class);
    var active = new java.util.concurrent.atomic.AtomicInteger();
    var peak = new java.util.concurrent.atomic.AtomicInteger();
    org.mockito.Mockito.when(
            writer.generate(
                org.mockito.ArgumentMatchers.anyString(),
                org.mockito.ArgumentMatchers.any(),
                org.mockito.ArgumentMatchers.anyMap(),
                org.mockito.ArgumentMatchers.any()))
        .thenThrow(new GeminiClient.Failure("not_configured"));
    org.mockito.Mockito.when(speech.speak(org.mockito.ArgumentMatchers.anyString()))
        .thenAnswer(
            call -> {
              peak.accumulateAndGet(active.incrementAndGet(), Math::max);
              Thread.sleep(300);
              active.decrementAndGet();
              String text = call.getArgument(0);
              byte mark = (byte) text.charAt(0);
              return new GeminiSpeech.Pcm(new byte[] {mark, mark}, 8_000);
            });
    var audio = new ArticleAudio(null, writer, speech, null, Runnable::run, 1, 4);
    // Um bloco só, com três parágrafos que não cabem num trecho de voz.
    String block =
        "A" + "a".repeat(1_000) + "\n\n" + "B" + "b".repeat(1_000) + "\n\nC" + "c".repeat(1_000);

    long started = System.nanoTime();
    var parts = audio.narrate(article(), java.util.List.of(block));
    long millis = (System.nanoTime() - started) / 1_000_000;

    assertThat(peak.get()).isEqualTo(3);
    assertThat(millis).isLessThan(800);
    byte[] pcm = parts.get(0).pcm();
    // Cada trecho: 2 bytes de voz e 0,25 s (2.000 amostras) de silêncio, na ordem do texto.
    assertThat((char) pcm[0]).isEqualTo('A');
    assertThat((char) pcm[2 + 4_000]).isEqualTo('B');
    assertThat((char) pcm[2 * (2 + 4_000)]).isEqualTo('C');
  }

  @Test
  void aBlockTheAiSummarizesOrFailsGoesWithTheOriginalText() {
    var writer = org.mockito.Mockito.mock(GeminiClient.class);
    var speech = org.mockito.Mockito.mock(GeminiSpeech.class);
    var audio = new ArticleAudio(null, writer, speech, null, Runnable::run, 1, 2);
    String block = "A Nvidia confirmou a fábrica no Brasil com investimento bilionário. ".repeat(5);
    org.mockito.Mockito.when(
            writer.generate(
                org.mockito.ArgumentMatchers.anyString(),
                org.mockito.ArgumentMatchers.any(),
                org.mockito.ArgumentMatchers.anyMap(),
                org.mockito.ArgumentMatchers.any()))
        .thenReturn(JSON.valueToTree(java.util.Map.of("script", "Resumo curto da matéria.")))
        .thenThrow(new GeminiClient.Failure("http_503"));
    assertThat(audio.script(article(), block, 0, 2)).isEqualTo(block.strip());
    assertThat(audio.script(article(), block, 1, 2)).isEqualTo(block.strip());
  }

  @Test
  void theVoiceRetriesWhenGeminiLimitsTheRate() {
    var writer = org.mockito.Mockito.mock(GeminiClient.class);
    var speech = org.mockito.Mockito.mock(GeminiSpeech.class);
    org.mockito.Mockito.when(
            writer.generate(
                org.mockito.ArgumentMatchers.anyString(),
                org.mockito.ArgumentMatchers.any(),
                org.mockito.ArgumentMatchers.anyMap(),
                org.mockito.ArgumentMatchers.any()))
        .thenThrow(new GeminiClient.Failure("not_configured"));
    org.mockito.Mockito.when(speech.speak(org.mockito.ArgumentMatchers.anyString()))
        .thenThrow(new GeminiClient.Failure("tts_http_429"))
        .thenReturn(new GeminiSpeech.Pcm(new byte[4], 24_000));
    var audio = new ArticleAudio(null, writer, speech, null, Runnable::run, 1, 2);
    var parts = audio.narrate(article(), java.util.List.of("Um bloco só."));
    assertThat(parts).hasSize(1);
    org.mockito.Mockito.verify(speech, org.mockito.Mockito.times(2))
        .speak(org.mockito.ArgumentMatchers.anyString());

    org.mockito.Mockito.when(speech.speak(org.mockito.ArgumentMatchers.anyString()))
        .thenThrow(new GeminiClient.Failure("tts_http_400"));
    assertThatThrownBy(() -> audio.narrate(article(), java.util.List.of("a", "b")))
        .hasMessage("tts_http_400");
  }
}
