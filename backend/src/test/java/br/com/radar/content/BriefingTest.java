package br.com.radar.content;

import static org.assertj.core.api.Assertions.assertThat;

import br.com.radar.content.ContentModels.Article;
import br.com.radar.content.ContentModels.Entity;
import br.com.radar.user.UserModels.Prefs;
import java.io.ByteArrayOutputStream;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import org.junit.jupiter.api.Test;

class BriefingTest {
  private static final Instant NOW = Instant.parse("2026-12-27T10:50:00Z"); // 7:50 em São Paulo

  private static Article article(
      String id, String title, String category, String urgency, boolean confirmed, Entity... who) {
    return new Article(
        id,
        title,
        List.of("Sinopse", "", ""),
        "Texto",
        category,
        null,
        null,
        null,
        NOW,
        NOW,
        List.of(new ContentModels.Source("g1", "https://g1.globo.com", null, null)),
        1,
        false,
        null,
        urgency,
        confirmed,
        1,
        null,
        null,
        List.of(who),
        null);
  }

  private static List<String> ids(List<Article> articles) {
    return articles.stream().map(Article::id).toList();
  }

  @Test
  void picksTheMainStoriesOfTheTopicsWithoutRepeating() {
    var recent =
        List.of(
            article("a1", "Nvidia apresenta processador Rubin", "chips", "normal", true),
            article("a2", "Processador Rubin: Nvidia apresenta novidade", "chips", "normal", true),
            article("a3", "Intel fecha fábrica alemã", "chips", "urgent", true),
            article("a4", "Samsung aumenta memórias HBM", "chips", "normal", true),
            article("b1", "Foguete brasileiro decola amanhã", "espaco", "normal", true),
            article("b2", "Rumor sobre satélite secreto", "espaco", "urgent", false),
            article(
                "c1",
                "OpenAI lança navegador próprio",
                "ia",
                "normal",
                true,
                new Entity("company", "openai", "OpenAI")));
    // Urgente primeiro; no máximo 2 por tema antes de repetir; rumor e assunto igual ficam fora.
    assertThat(ids(Briefing.pick(recent, List.of("chips", "espaco"), List.of(), Set.of(), 3)))
        .containsExactly("a3", "a1", "b1");
    assertThat(ids(Briefing.pick(recent, List.of("chips", "espaco"), List.of(), Set.of(), 8)))
        .containsExactly("a3", "a1", "b1", "a4");
    assertThat(ids(Briefing.pick(recent, List.of("espaco"), List.of("openai"), Set.of("b1"), 8)))
        .containsExactly("c1");
    assertThat(Briefing.pick(recent, List.of(), List.of(), Set.of(), 8)).hasSize(5);
  }

  @Test
  void assemblesTheWavAndLoadsOnlyThePartsThatAreRead() throws Exception {
    byte[] first = {1, 2, 3, 4}, second = {5, 6, 7, 8, 9, 10};
    var loaded = new ArrayList<Integer>();
    var wav =
        new BriefingWav(
            24_000,
            List.of(4, 6),
            i -> {
              loaded.add(i);
              return i == 0 ? first : second;
            });
    byte[] whole = wav.getInputStream().readAllBytes();
    var pcm = new ByteArrayOutputStream();
    pcm.writeBytes(first);
    pcm.writeBytes(second);
    assertThat(whole).isEqualTo(ArticleAudio.wav(pcm.toByteArray(), 24_000));
    assertThat(wav.contentLength()).isEqualTo(whole.length);

    for (int from = 0; from <= whole.length; from++) {
      var in = wav.getInputStream();
      assertThat(in.skip(from)).isEqualTo(from);
      assertThat(in.readAllBytes())
          .isEqualTo(java.util.Arrays.copyOfRange(whole, from, whole.length));
    }
    loaded.clear();
    var in = wav.getInputStream();
    in.skip(44 + 5);
    assertThat(in.read()).isEqualTo(6);
    assertThat(loaded).containsExactly(1);
    assertThat(wav.getInputStream().skip(1000)).isEqualTo(whole.length);
  }

  @Test
  void theFirstDigestTimeIsTheBriefingTime() {
    var morning =
        new BriefingMorning(null, null, null, true, Clock.fixed(NOW, java.time.ZoneOffset.UTC));
    assertThat(morning.untilDue(prefs("18:00", "08:00"))).isEqualTo(Duration.ofMinutes(10));
    assertThat(morning.untilDue(prefs("07:30"))).isEqualTo(Duration.ofMinutes(-20));
    assertThat(morning.untilDue(prefs())).isNull();
    assertThat(BriefingMorning.length(40)).isEqualTo("menos de 1 minuto");
    assertThat(BriefingMorning.length(70)).isEqualTo("1 minuto");
    assertThat(BriefingMorning.length(285)).isEqualTo("5 minutos");
  }

  private static Prefs prefs(String... times) {
    return new Prefs(List.of(), "balanced", List.of(times), null, false, true, List.of());
  }
}
