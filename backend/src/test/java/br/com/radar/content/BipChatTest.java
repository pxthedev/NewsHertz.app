package br.com.radar.content;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import br.com.radar.common.ApiException;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;

class BipChatTest {
  private static final Instant NOW = Instant.parse("2026-12-16T12:00:00Z");
  private static final ObjectMapper JSON = new ObjectMapper();

  /** Gemini falso: guarda o que recebeu e devolve uma resposta fixa. */
  static class FakeGemini extends GeminiClient {
    final List<Object> inputs = new ArrayList<>();
    String output = "{\"reply\":\"Oi! Olha essa.\",\"articleIds\":[\"pix\",\"inventada\"]}";

    FakeGemini() {
      super(JSON, "chave-de-teste", "gemini-3.5-flash-lite");
    }

    @Override
    public JsonNode generate(String instructions, Object input, Map<String, Object> schema) {
      inputs.add(input);
      try {
        return JSON.readTree(output);
      } catch (Exception e) {
        throw new GeminiClient.Failure("invalid_json");
      }
    }
  }

  private static BipChat chat(FakeGemini gemini) {
    return new BipChat(gemini, Clock.fixed(NOW, ZoneOffset.UTC));
  }

  private static List<BipChat.Message> ask(String text) {
    return List.of(new BipChat.Message("user", text));
  }

  @Test
  void answersWithOnlyArticlesFromTheFeed() {
    var gemini = new FakeGemini();
    var reply = chat(gemini).answer("u1", ask("Novidade do Pix?"), "pt", List.of(article("pix")));

    assertThat(reply.reply()).isEqualTo("Oi! Olha essa.");
    // O id inventado pelo modelo é descartado.
    assertThat(reply.articles()).extracting(ContentModels.Article::id).containsExactly("pix");
    @SuppressWarnings("unchecked")
    var input = (Map<String, Object>) gemini.inputs.get(0);
    assertThat(input.get("language")).isEqualTo("Brazilian Portuguese");
    assertThat((List<?>) input.get("articles")).hasSize(1);
    assertThat((List<?>) input.get("conversation")).hasSize(1);
  }

  @Test
  void putsTheArticleBeingReadFirstWithoutRepeatingIt() {
    var gemini = new FakeGemini();
    chat(gemini)
        .answer(
            "u1",
            ask("Me explica isso?"),
            "pt",
            List.of(article("a"), article("pix"), article("b")),
            article("pix"));

    @SuppressWarnings("unchecked")
    var input = (Map<String, Object>) gemini.inputs.get(0);
    assertThat(input.get("readingArticleId")).isEqualTo("pix");
    @SuppressWarnings("unchecked")
    var articles = (List<Map<String, Object>>) input.get("articles");
    assertThat(articles).extracting(a -> a.get("id")).containsExactly("pix", "a", "b");
  }

  @Test
  void leavesReadingOutWhenNoArticleIsOpen() {
    var gemini = new FakeGemini();
    chat(gemini).answer("u1", ask("oi"), "pt", List.of(article("a")));

    @SuppressWarnings("unchecked")
    var input = (Map<String, Object>) gemini.inputs.get(0);
    assertThat(input).doesNotContainKey("readingArticleId");
  }

  @Test
  void rejectsInvalidConversations() {
    var bip = chat(new FakeGemini());
    assertThatThrownBy(() -> bip.answer("u1", List.of(), "pt", List.of()))
        .isInstanceOf(ApiException.class);
    assertThatThrownBy(() -> bip.answer("u1", ask("x".repeat(501)), "pt", List.of()))
        .isInstanceOf(ApiException.class);
    assertThatThrownBy(
            () ->
                bip.answer(
                    "u1",
                    List.of(new BipChat.Message("user", "oi"), new BipChat.Message("bip", "oi!")),
                    "pt",
                    List.of()))
        .isInstanceOf(ApiException.class);
    assertThatThrownBy(
            () -> bip.answer("u1", List.of(new BipChat.Message("system", "oi")), "pt", List.of()))
        .isInstanceOf(ApiException.class);
    assertThatThrownBy(() -> bip.answer("u1", ask("oi"), "fr", List.of()))
        .isInstanceOf(ApiException.class);
  }

  @Test
  void limitsMessagesPerMinute() {
    var bip = chat(new FakeGemini());
    for (int i = 0; i < BipChat.PER_MINUTE; i++) bip.answer("u1", ask("oi"), "pt", List.of());
    assertThatThrownBy(() -> bip.answer("u1", ask("oi"), "pt", List.of()))
        .isInstanceOfSatisfying(
            ApiException.class, e -> assertThat(e.code).isEqualTo("rate_limited"));
    // Outra pessoa não é afetada.
    assertThat(bip.answer("u2", ask("oi"), "pt", List.of()).reply()).isNotBlank();
  }

  @Test
  void reportsFailureWhenModelReturnsNothing() {
    var gemini = new FakeGemini();
    gemini.output = "{\"reply\":\"  \",\"articleIds\":[]}";
    assertThatThrownBy(() -> chat(gemini).answer("u1", ask("oi"), "pt", List.of()))
        .isInstanceOfSatisfying(
            ApiException.class, e -> assertThat(e.code).isEqualTo("bip_failed"));
  }

  @Test
  void unavailableWithoutKey() {
    var bip = new BipChat(new GeminiClient(JSON, "", "gemini-3.5-flash-lite"));
    assertThatThrownBy(() -> bip.answer("u1", ask("oi"), "pt", List.of()))
        .isInstanceOfSatisfying(
            ApiException.class, e -> assertThat(e.code).isEqualTo("bip_unavailable"));
  }

  private static ContentModels.Article article(String id) {
    return new ContentModels.Article(
        id,
        "Pix ganha nova função",
        List.of("O Banco Central anunciou a novidade.", "", ""),
        "Corpo",
        "ia",
        null,
        null,
        null,
        NOW,
        NOW,
        List.of(new ContentModels.Source("Veículo", "https://example.com", null, null)),
        1,
        false,
        null,
        "normal",
        true,
        2,
        null,
        null,
        List.of(),
        null);
  }
}
