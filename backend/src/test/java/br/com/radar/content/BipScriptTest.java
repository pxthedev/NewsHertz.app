package br.com.radar.content;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import br.com.radar.common.ApiException;
import br.com.radar.user.Plans;
import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.List;
import java.util.Map;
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
    var clock = Clock.fixed(NOW, ZoneOffset.UTC);
    return new BipScript(new BipChat(gemini, clock), gemini, clock);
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
    // A seção sem narração some; a duração absurda é limitada.
    assertThat(result.sections())
        .extracting(BipScript.Section::heading)
        .containsExactly("O que muda", "Quando");
    assertThat(result.sections().get(1).seconds()).isEqualTo(120);
    assertThat(result.durationSeconds()).isEqualTo(6 + 20 + 120);
    assertThat(result.hashtags()).containsExactly("pix", "tecnologia", "comespaço");
    assertThat(result.articles()).extracting(ContentModels.Article::id).containsExactly("pix");

    @SuppressWarnings("unchecked")
    var input = (Map<String, Object>) gemini.inputs.get(0);
    assertThat(input.get("targetSeconds")).isEqualTo(60);
    assertThat((List<?>) input.get("articles")).hasSize(1);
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
