package br.com.radar.content;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import br.com.radar.common.ApiException;
import br.com.radar.user.Plans;
import com.fasterxml.jackson.databind.JsonNode;
import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.List;
import java.util.Map;
import java.util.function.UnaryOperator;
import org.junit.jupiter.api.Test;

class BipScriptTest {
  private static final Instant NOW = Instant.parse("2026-12-18T12:00:00Z");

  private static final String OUTPUT =
      """
      {"title":"Pix novo","hook":"O Pix mudou de novo!",
       "sections":[
         {"heading":"O que muda","narration":"O Banco Central anunciou a novidade.",
          "visual":"Print da matéria","seconds":20},
         {"heading":"Vazio","narration":"  ","visual":"x","seconds":5},
         {"heading":"Quando","narration":"Começa no ano que vem.","visual":"Calendário",
          "seconds":999}],
       "callToAction":"Siga para mais.","caption":"Pix ganha função nova.",
       "hashtags":["#pix","tecnologia","pix","com espaço"]}
      """;

  private static BipScript script(BipChatTest.FakeGemini gemini) {
    return script(gemini, url -> "");
  }

  private static BipScript script(BipChatTest.FakeGemini gemini, UnaryOperator<String> pages) {
    var clock = Clock.fixed(NOW, ZoneOffset.UTC);
    return new BipScript(new BipChat(gemini, clock), gemini, pages, clock);
  }

  private static String output(int words) {
    return OUTPUT.replace("O Banco Central anunciou a novidade.", "fato ".repeat(words).strip());
  }

  @SuppressWarnings("unchecked")
  private static List<Map<String, String>> texts(BipChatTest.FakeGemini gemini) {
    var input = (Map<String, Object>) gemini.inputs.get(0);
    return (List<Map<String, String>>)
        ((List<Map<String, Object>>) input.get("articles")).get(0).get("texts");
  }

  @Test
  void writesAScriptOnlyFromTheChosenArticles() {
    var gemini = new BipChatTest.FakeGemini();
    gemini.output = OUTPUT;
    var result =
        script(gemini)
            .write("u1", Plans.PRO, List.of(BipChatTest.article("pix")), "short", null, "pt");

    assertThat(result.format()).isEqualTo("short");
    assertThat(result.hook()).isEqualTo("O Pix mudou de novo!");
    // A seção sem narração some; o tempo sai da fala, não do palpite do modelo.
    assertThat(result.sections())
        .extracting(BipScript.Section::heading)
        .containsExactly("O que muda", "Quando");
    assertThat(result.sections().get(1).seconds()).isEqualTo(2);
    assertThat(result.durationSeconds()).isEqualTo(6 + 2 + 2);
    assertThat(result.hashtags()).containsExactly("pix", "tecnologia", "comespaço");
    assertThat(result.articles()).extracting(ContentModels.Article::id).containsExactly("pix");

    @SuppressWarnings("unchecked")
    var input = (Map<String, Object>) gemini.inputs.get(0);
    assertThat(input.get("targetSeconds")).isEqualTo(60);
    assertThat((List<?>) input.get("articles")).hasSize(1);
  }

  @Test
  void readsTheWholeStoryFromTheOutlet() {
    var gemini = new BipChatTest.FakeGemini();
    gemini.output = output(105);
    String page = "O Pix ganha nova função em 2027. ".repeat(400);
    script(gemini, url -> page)
        .write("u1", Plans.PRO, List.of(BipChatTest.article("pix")), "short", null, "pt");

    var texts = texts(gemini);
    assertThat(texts).hasSize(1);
    assertThat(texts.get(0)).containsEntry("outlet", "Veículo");
    assertThat(texts.get(0).get("text")).hasSizeBetween(8_000, BipScript.MAX_TEXT);
    // A fala já preenche o vídeo: não gasta uma revisão.
    assertThat(gemini.inputs).hasSize(1);
  }

  @Test
  void ignoresPagesThatFailOrTalkAboutSomethingElse() {
    var other = new BipChatTest.FakeGemini();
    other.output = output(105);
    script(other, url -> "Receita de bolo de cenoura com cobertura. ".repeat(40))
        .write("u1", Plans.PRO, List.of(BipChatTest.article("pix")), "short", null, "pt");
    assertThat(texts(other)).containsExactly(Map.of("outlet", "Veículo", "text", "Corpo"));

    var broken = new BipChatTest.FakeGemini();
    broken.output = output(105);
    script(
            broken,
            url -> {
              throw new IllegalStateException("fora do ar");
            })
        .write("u1", Plans.PRO, List.of(BipChatTest.article("pix")), "short", null, "pt");
    assertThat(texts(broken)).containsExactly(Map.of("outlet", "Veículo", "text", "Corpo"));
  }

  @Test
  void revisesAScriptTooShortForTheVideoAndKeepsTheBestVersion() {
    var gemini =
        new BipChatTest.FakeGemini() {
          @Override
          public JsonNode generate(String rules, Object input, Map<String, Object> schema) {
            output = BipScriptTest.output(((Map<?, ?>) input).containsKey("draft") ? 105 : 30);
            return super.generate(rules, input, schema);
          }
        };
    var result =
        script(gemini)
            .write("u1", Plans.PRO, List.of(BipChatTest.article("pix")), "short", null, "pt");
    assertThat(gemini.inputs).hasSize(2);
    assertThat(result.durationSeconds()).isBetween(45, 60);
  }

  @Test
  void keepsTheFirstScriptWhenTheRevisionFails() {
    var gemini =
        new BipChatTest.FakeGemini() {
          @Override
          public JsonNode generate(String rules, Object input, Map<String, Object> schema) {
            if (((Map<?, ?>) input).containsKey("draft")) throw new Failure("timeout");
            return super.generate(rules, input, schema);
          }
        };
    gemini.output = output(30);
    var result =
        script(gemini)
            .write("u1", Plans.PRO, List.of(BipChatTest.article("pix")), "short", null, "pt");
    assertThat(result.sections()).hasSize(2);
  }

  @Test
  void doesNotAskForALongVideoWhenTheStoryIsShort() {
    var small =
        List.<Map<String, Object>>of(Map.of("texts", List.of(Map.of("text", "a ".repeat(300)))));
    assertThat(BipScript.Length.of(BipScript.Format.LONG, small))
        .isEqualTo(new BipScript.Length(191, 255));
    var big =
        List.<Map<String, Object>>of(Map.of("texts", List.of(Map.of("text", "a ".repeat(3000)))));
    assertThat(BipScript.Length.of(BipScript.Format.LONG, big).max()).isEqualTo(660);
  }

  @Test
  void prefersThePageWhenTheStoredBodyIsOnlyAnExcerpt() {
    var a = BipChatTest.article("pix");
    var excerpt =
        new ContentModels.Article(
            a.id(),
            a.title(),
            a.summary(),
            "Trecho do Pix. ".repeat(30),
            a.category(),
            null,
            null,
            null,
            NOW,
            NOW,
            a.sources(),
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
    var gemini = new BipChatTest.FakeGemini();
    gemini.output = output(105);
    String page = "O Pix ganha nova função em 2027. ".repeat(60).strip();
    script(gemini, url -> page).write("u1", Plans.PRO, List.of(excerpt), "short", null, "pt");
    assertThat(texts(gemini)).containsExactly(Map.of("outlet", "Veículo", "text", page));

    var offline = new BipChatTest.FakeGemini();
    offline.output = output(105);
    script(offline).write("u1", Plans.PRO, List.of(excerpt), "short", null, "pt");
    assertThat(texts(offline).get(0).get("text")).startsWith("Trecho do Pix.");
  }

  @Test
  void isOnlyForPro() {
    var gemini = new BipChatTest.FakeGemini();
    assertThatThrownBy(
            () ->
                script(gemini)
                    .write("u1", Plans.FREE, List.of(BipChatTest.article("pix")), null, null, "pt"))
        .isInstanceOfSatisfying(
            ApiException.class, e -> assertThat(e.code).isEqualTo("pro_required"));
    assertThat(gemini.inputs).isEmpty();
  }

  @Test
  void rejectsBadRequests() {
    var bip = script(new BipChatTest.FakeGemini());
    var one = List.of(BipChatTest.article("pix"));
    assertThatThrownBy(() -> bip.write("u1", Plans.PRO, List.of(), null, null, "pt"))
        .isInstanceOf(ApiException.class);
    assertThatThrownBy(() -> bip.write("u1", Plans.PRO, one, "medio", null, "pt"))
        .isInstanceOf(ApiException.class);
    assertThatThrownBy(() -> bip.write("u1", Plans.PRO, one, null, "bravo", "pt"))
        .isInstanceOf(ApiException.class);
    assertThatThrownBy(() -> bip.write("u1", Plans.PRO, one, null, null, "fr"))
        .isInstanceOf(ApiException.class);
  }

  @Test
  void failsWhenTheModelReturnsNoSections() {
    var gemini = new BipChatTest.FakeGemini();
    gemini.output = "{\"title\":\"x\",\"hook\":\"oi\",\"sections\":[],\"hashtags\":[]}";
    assertThatThrownBy(
            () ->
                script(gemini)
                    .write(
                        "u1", Plans.PRO, List.of(BipChatTest.article("pix")), "long", null, "pt"))
        .isInstanceOfSatisfying(
            ApiException.class, e -> assertThat(e.code).isEqualTo("bip_failed"));
  }
}
