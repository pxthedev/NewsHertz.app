package br.com.radar.content;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import br.com.radar.common.ApiException;
import br.com.radar.user.Plans;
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

    @Override
    public JsonNode generate(
        String instructions,
        Object input,
        Map<String, Object> schema,
        java.time.Duration timeout,
        Thinking thinking) {
      return generate(instructions, input, schema);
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
    var reply =
        chat(gemini)
            .answer("u1", Plans.PRO, ask("Novidade do Pix?"), "pt", List.of(article("pix")));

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
  void aLongBipReplyDoesNotBlockTheNextMessage() {
    var gemini = new FakeGemini();
    var messages =
        List.of(
            new BipChat.Message("user", "Oi"),
            new BipChat.Message("bip", "a".repeat(600)),
            new BipChat.Message("user", "E aí?"));
    assertThat(chat(gemini).answer("u1", Plans.PRO, messages, "pt", List.of()).reply())
        .isNotBlank();
    assertThatThrownBy(
            () -> chat(gemini).answer("u1", Plans.PRO, ask("a".repeat(501)), "pt", List.of()))
        .isInstanceOf(ApiException.class);
  }

  @Test
  void putsTheArticleBeingReadFirstWithoutRepeatingIt() {
    var gemini = new FakeGemini();
    chat(gemini)
        .answer(
            "u1",
            Plans.PRO,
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
    chat(gemini).answer("u1", Plans.PRO, ask("oi"), "pt", List.of(article("a")));

    @SuppressWarnings("unchecked")
    var input = (Map<String, Object>) gemini.inputs.get(0);
    assertThat(input).doesNotContainKey("readingArticleId");
  }

  @Test
  void rejectsInvalidConversations() {
    var bip = chat(new FakeGemini());
    assertThatThrownBy(() -> bip.answer("u1", Plans.PRO, List.of(), "pt", List.of()))
        .isInstanceOf(ApiException.class);
    assertThatThrownBy(() -> bip.answer("u1", Plans.PRO, ask("x".repeat(501)), "pt", List.of()))
        .isInstanceOf(ApiException.class);
    assertThatThrownBy(
            () ->
                bip.answer(
                    "u1",
                    Plans.PRO,
                    List.of(new BipChat.Message("user", "oi"), new BipChat.Message("bip", "oi!")),
                    "pt",
                    List.of()))
        .isInstanceOf(ApiException.class);
    assertThatThrownBy(
            () ->
                bip.answer(
                    "u1", Plans.PRO, List.of(new BipChat.Message("system", "oi")), "pt", List.of()))
        .isInstanceOf(ApiException.class);
    assertThatThrownBy(() -> bip.answer("u1", Plans.PRO, ask("oi"), "fr", List.of()))
        .isInstanceOf(ApiException.class);
  }

  @Test
  void limitsMessagesPerMinute() {
    var bip = chat(new FakeGemini());
    for (int i = 0; i < BipChat.PER_MINUTE; i++)
      bip.answer("u1", Plans.PRO, ask("oi"), "pt", List.of());
    assertThatThrownBy(() -> bip.answer("u1", Plans.PRO, ask("oi"), "pt", List.of()))
        .isInstanceOfSatisfying(
            ApiException.class, e -> assertThat(e.code).isEqualTo("rate_limited"));
    // Outra pessoa não é afetada.
    assertThat(bip.answer("u2", Plans.PRO, ask("oi"), "pt", List.of()).reply()).isNotBlank();
  }

  @Test
  void reportsFailureWhenModelReturnsNothing() {
    var gemini = new FakeGemini();
    gemini.output = "{\"reply\":\"  \",\"articleIds\":[]}";
    assertThatThrownBy(() -> chat(gemini).answer("u1", Plans.PRO, ask("oi"), "pt", List.of()))
        .isInstanceOfSatisfying(
            ApiException.class, e -> assertThat(e.code).isEqualTo("bip_failed"));
  }

  @Test
  void unavailableWithoutKey() {
    var bip = new BipChat(new GeminiClient(JSON, "", "gemini-3.5-flash-lite"));
    assertThatThrownBy(() -> bip.answer("u1", Plans.PRO, ask("oi"), "pt", List.of()))
        .isInstanceOfSatisfying(
            ApiException.class, e -> assertThat(e.code).isEqualTo("bip_unavailable"));
  }

  @Test
  void freePlanHasASmallerDailyQuota() {
    // Espalha as mensagens em minutos diferentes para não cair no limite por minuto.
    var clock = new MutableClock(NOW);
    var bip = new BipChat(new FakeGemini(), clock);
    for (int i = 0; i < Plans.BIP_DAILY_FREE; i++) {
      bip.answer("u1", Plans.FREE, ask("oi"), "pt", List.of());
      clock.now = clock.now.plusSeconds(60);
    }
    var usage = bip.usage("u1", Plans.FREE);
    assertThat(usage.used()).isEqualTo(Plans.BIP_DAILY_FREE);
    assertThat(usage.remaining()).isZero();
    var b = bip;
    assertThatThrownBy(() -> b.answer("u1", Plans.FREE, ask("oi"), "pt", List.of()))
        .isInstanceOfSatisfying(
            ApiException.class, e -> assertThat(e.code).isEqualTo("plan_limit"));
    // Ao virar Pro, a mesma pessoa continua conversando no mesmo dia.
    assertThat(b.answer("u1", Plans.PRO, ask("oi"), "pt", List.of()).reply()).isNotBlank();
    assertThat(b.usage("u1", Plans.PRO).limit()).isEqualTo(Plans.BIP_DAILY_PRO);
    // No dia seguinte a conta zera.
    clock.now = NOW.plusSeconds(86_400);
    assertThat(b.usage("u1", Plans.FREE).used()).isZero();
  }

  @Test
  void refusedMessagesDoNotCount() {
    // Pro: a cota do dia é maior que o limite por minuto, então quem recusa é o minuto.
    var bip = chat(new FakeGemini());
    for (int i = 0; i < BipChat.PER_MINUTE; i++)
      bip.answer("u1", Plans.PRO, ask("oi"), "pt", List.of());
    for (int i = 0; i < 3; i++) {
      assertThatThrownBy(() -> bip.answer("u1", Plans.PRO, ask("oi"), "pt", List.of()))
          .isInstanceOf(ApiException.class);
    }
    assertThat(bip.usage("u1", Plans.PRO).used()).isEqualTo(BipChat.PER_MINUTE);
  }

  static class MutableClock extends Clock {
    Instant now;

    MutableClock(Instant now) {
      this.now = now;
    }

    @Override
    public java.time.ZoneId getZone() {
      return ZoneOffset.UTC;
    }

    @Override
    public Clock withZone(java.time.ZoneId zone) {
      return this;
    }

    @Override
    public Instant instant() {
      return now;
    }
  }

  static ContentModels.Article article(String id) {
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
