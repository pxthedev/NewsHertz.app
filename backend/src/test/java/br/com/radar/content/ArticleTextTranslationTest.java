package br.com.radar.content;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import br.com.radar.common.ApiException;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.function.Function;
import java.util.stream.IntStream;
import org.junit.jupiter.api.Test;

class ArticleTextTranslationTest {
  private static final ObjectMapper JSON = new ObjectMapper();

  /** IA falsa: responde ao campo pedido com a função do teste e anota as entradas. */
  static class Fake extends GeminiClient {
    final List<List<String>> inputs = Collections.synchronizedList(new ArrayList<>());
    final Function<List<String>, List<String>> answer;

    Fake(Function<List<String>, List<String>> answer) {
      super(JSON, "chave", "gemini-3.5-flash-lite");
      this.answer = answer;
    }

    @Override
    @SuppressWarnings("unchecked")
    public JsonNode generate(
        String instructions, Object input, Map<String, Object> schema, Duration timeout) {
      var map = (Map<String, Object>) input;
      String field = map.containsKey("titles") ? "titles" : "paragraphs";
      var texts = List.copyOf((List<String>) map.get(field));
      inputs.add(texts);
      return JSON.valueToTree(Map.of(field, answer.apply(texts)));
    }
  }

  private static List<String> translated(List<String> texts) {
    return texts.stream().map(t -> "pt:" + t).toList();
  }

  @Test
  void translatesInBlocksKeepingTheOrderAndRemembersTheResult() {
    var ai = new Fake(ArticleTextTranslationTest::translated);
    var service = new ArticleTextTranslation(ai);
    var text = IntStream.range(0, 20).mapToObj(i -> i + "x".repeat(900)).toList();

    assertThat(service.translate("ana", text, "pt")).isEqualTo(translated(text));
    assertThat(ai.inputs).hasSizeGreaterThan(3).allMatch(block -> block.size() <= 4);
    int calls = ai.inputs.size();
    service.translate("bia", text, "pt");
    assertThat(ai.inputs).hasSize(calls);
  }

  @Test
  void splitsTheBlockWhenTheAiMergesParagraphs() {
    var ai = new Fake(texts -> texts.size() > 1 ? List.of("tudo junto") : translated(texts));
    assertThat(new ArticleTextTranslation(ai).translate(List.of("a", "b", "c"), "pt"))
        .containsExactly("pt:a", "pt:b", "pt:c");
  }

  @Test
  void failsWholeWhenABlockFailsAndLimitsNewTextsPerDay() {
    var broken =
        new Fake(
            texts -> {
              throw new GeminiClient.Failure("http_400");
            });
    assertThatThrownBy(() -> new ArticleTextTranslation(broken).translate(List.of("a"), "pt"))
        .isInstanceOf(ApiException.class);

    var service = new ArticleTextTranslation(new Fake(ArticleTextTranslationTest::translated));
    for (int i = 0; i < ArticleTextTranslation.DAILY; i++)
      service.translate("ana", List.of("texto " + i), "pt");
    assertThatThrownBy(() -> service.translate("ana", List.of("mais um"), "pt"))
        .isInstanceOf(ApiException.class);
    assertThat(service.translate("ana", List.of("texto 59"), "pt")).hasSize(1);
    assertThat(service.translate("bia", List.of("mais um"), "pt")).hasSize(1);
  }

  @Test
  void asksAgainWhenThePortugueseTitleLostItsAccents() {
    var answers =
        new ArrayList<>(
            List.of("As maiores historias de seguranca", "As maiores histórias de segurança"));
    var ai = new Fake(texts -> List.of(answers.removeFirst()));
    assertThat(new ArticleTranslation(ai).portugueseTitle("The biggest security stories"))
        .contains("As maiores histórias de segurança");
    assertThat(ai.inputs).hasSize(2);
  }

  @Test
  void recognizesTitlesWithoutAccents() {
    for (String bad :
        List.of("Atualizacao do iPhone", "Google nao libera", "Meta demite 2 milhoes de bots"))
      assertThat(ArticleTranslation.missingAccents(bad)).as(bad).isTrue();
    for (String good :
        List.of(
            "Atualização do iPhone",
            "Google remove o Camera Coach do Pixel",
            "Apple lança o iPhone 20 Pro",
            "Histórias de segurança"))
      assertThat(ArticleTranslation.missingAccents(good)).as(good).isFalse();
  }
}
