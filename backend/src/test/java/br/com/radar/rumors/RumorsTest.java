package br.com.radar.rumors;

import static org.assertj.core.api.Assertions.assertThat;

import br.com.radar.content.ContentModels.Article;
import br.com.radar.content.ContentModels.Source;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.time.Duration;
import java.time.Instant;
import java.util.List;
import org.junit.jupiter.api.Test;

class RumorsTest {
  private static final Instant POSTED = Instant.parse("2026-12-01T12:00:00Z");

  @Test
  void acceptsTechRumorsAndRejectsOfficialNewsPromotionsAndOffTopicPosts() {
    var leak =
        RumorFilter.classify(
            "Apple is expected to launch the iPhone 18 Fold next fall, according to sources",
            false,
            800,
            50);
    assertThat(leak.accepted()).isTrue();
    assertThat(leak.category()).isEqualTo("gadgets");
    assertThat(leak.signals()).contains("fontes", "lancamento-futuro");

    assertThat(
            RumorFilter.classify(
                    "Segundo fontes, a Samsung vai lançar o Galaxy S27 em janeiro", false, 120, 50)
                .accepted())
        .isTrue();
    assertThat(
            RumorFilter.classify("Apple officially announced the iPhone 18 today", false, 5000, 50)
                .accepted())
        .isFalse();
    assertThat(
            RumorFilter.classify("Sorteio de um iPhone 18 vazado! Use o código", false, 5000, 50)
                .accepted())
        .isFalse();
    assertThat(
            RumorFilter.classify("Rumor: o técnico do time deve sair amanhã", false, 5000, 50)
                .accepted())
        .isFalse();
  }

  @Test
  void requiresRumorSignalAndEngagementOnlyFromUnwatchedAccounts() {
    String text = "Nvidia RTX 5090 Ti spotted with 32GB";
    assertThat(RumorFilter.classify(text, true, 0, 50).accepted()).isTrue();
    assertThat(RumorFilter.classify(text, false, 10_000, 50).accepted()).isFalse();
    assertThat(RumorFilter.classify("Leaked: " + text, false, 10, 50).accepted()).isFalse();
    assertThat(RumorFilter.classify("Leaked: " + text, false, 100, 50).accepted()).isTrue();
  }

  @Test
  void joinsBrandAndVersionIntoTheSameTokenOnBothSides() {
    var keys =
        RumorFilter.keys("Leak: Apple plans the iPhone 18 Pro with a new A20 chip. GPT-6 too");
    assertThat(keys.anchors()).contains("apple", "iphone", "iphone18", "a20", "gpt6");
    assertThat(RumorFilter.tokens("Apple apresenta iPhone 18 Pro com chip A20"))
        .contains("iphone18", "a20", "apple");
    // Ano não vira modelo.
    assertThat(RumorFilter.tokens("iPhone em 2027")).doesNotContain("em2027", "iphone2027");
  }

  @Test
  void confirmsWhenALaterArticleNamesTheSameModel() {
    var keys = RumorFilter.keys("Apple is reportedly preparing the iPhone 18 Fold for 2026");
    var early = candidate("early", "Apple prepara iPhone 18 dobrável", POSTED.plusSeconds(60));
    var unrelated = candidate("other", "Apple lança novo iPad", POSTED.plus(Duration.ofDays(1)));
    var later =
        candidate("later", "Apple confirma iPhone 18 dobrável", POSTED.plus(Duration.ofDays(30)));
    var match =
        ScoopMatcher.best(POSTED, keys.keys(), keys.anchors(), List.of(early, unrelated, later));
    assertThat(match).isPresent();
    assertThat(match.get().article().id()).isEqualTo("later");
  }

  @Test
  void brandAloneDoesNotConfirmARumor() {
    var keys = RumorFilter.keys("Samsung Galaxy S27 Ultra leaked with 200MP camera");
    var generic =
        candidate("a", "Samsung anuncia novos Galaxy Buds", POSTED.plus(Duration.ofDays(2)));
    assertThat(ScoopMatcher.best(POSTED, keys.keys(), keys.anchors(), List.of(generic))).isEmpty();
    var real =
        candidate(
            "b", "Galaxy S27 Ultra chega com câmera de 200 MP", POSTED.plus(Duration.ofDays(40)));
    assertThat(ScoopMatcher.best(POSTED, keys.keys(), keys.anchors(), List.of(generic, real)))
        .get()
        .extracting(m -> m.article().id())
        .isEqualTo("b");
  }

  @Test
  void parsesSearchResponseWithLongPostsAndAuthors() throws Exception {
    String body =
        """
        {"data":[{"id":"1900","text":"short…","author_id":"7","created_at":"2026-12-01T12:00:00.000Z",
          "lang":"en","note_tweet":{"text":"long full text"},
          "public_metrics":{"like_count":42,"retweet_count":3,"reply_count":1,"quote_count":0}},
          {"id":"1901","text":"no author","author_id":"9","created_at":"2026-12-01T12:00:00.000Z"}],
         "includes":{"users":[{"id":"7","username":"markgurman","name":"Mark","verified":true}]},
         "meta":{"newest_id":"1901","result_count":2}}
        """;
    var result = XClient.parse(new ObjectMapper().readTree(body));
    assertThat(result.newestId()).isEqualTo("1901");
    assertThat(result.posts()).hasSize(1);
    var post = result.posts().getFirst();
    assertThat(post.text()).isEqualTo("long full text");
    assertThat(post.likes()).isEqualTo(42);
    assertThat(post.url()).isEqualTo("https://x.com/markgurman/status/1900");
  }

  @Test
  void parsesAttachedPhotosAndVideoPreviews() throws Exception {
    String body =
        """
        {"data":[{"id":"1","text":"leak","author_id":"7","created_at":"2026-12-01T12:00:00.000Z",
          "attachments":{"media_keys":["3_1","7_2","3_missing"]}}],
         "includes":{"users":[{"id":"7","username":"evleaks","name":"Evan"}],
           "media":[{"media_key":"3_1","type":"photo","url":"https://pbs.twimg.com/media/a.jpg",
                     "alt_text":"Render"},
                    {"media_key":"7_2","type":"video",
                     "preview_image_url":"https://pbs.twimg.com/ext/b.jpg"}]},
         "meta":{"newest_id":"1"}}
        """;
    var post = XClient.parse(new ObjectMapper().readTree(body)).posts().getFirst();
    assertThat(post.media())
        .containsExactly(
            new XClient.Media("photo", "https://pbs.twimg.com/media/a.jpg", "Render"),
            new XClient.Media("video", "https://pbs.twimg.com/ext/b.jpg", null));
    assertThat(post.media().get(0).photo()).isTrue();
    assertThat(post.media().get(1).photo()).isFalse();
  }

  @Test
  void downloadsPhotosOnlyFromXMediaHosts() {
    var hosts = java.util.Set.of("pbs.twimg.com", "127.0.0.1");
    assertThat(
            PhotoTranscriber.allowed(
                java.net.URI.create("https://pbs.twimg.com/media/a.jpg"), hosts))
        .isTrue();
    assertThat(
            PhotoTranscriber.allowed(
                java.net.URI.create("http://pbs.twimg.com/media/a.jpg"), hosts))
        .isFalse();
    assertThat(PhotoTranscriber.allowed(java.net.URI.create("https://evil.example/a.jpg"), hosts))
        .isFalse();
    assertThat(PhotoTranscriber.allowed(java.net.URI.create("http://127.0.0.1:8099/a.png"), hosts))
        .isTrue();
  }

  @Test
  void writesPhotoTranscriptionsAfterThePostText() {
    var one =
        PhotoTranscriber.bodySection(
            List.of(
                new PhotoTranscriber.Transcription(
                    "u", "Print de especificação", "A20 Pro\n12GB")));
    assertThat(one)
        .isEqualTo("\n\nNa foto do post: Print de especificação\n\nTexto na foto:\nA20 Pro\n12GB");
    var two =
        PhotoTranscriber.bodySection(
            List.of(
                new PhotoTranscriber.Transcription("u", "Render frontal", ""),
                new PhotoTranscriber.Transcription("u", "Render traseiro", "")));
    assertThat(two)
        .isEqualTo("\n\nNa foto 1 do post: Render frontal\n\nNa foto 2 do post: Render traseiro");
  }

  @Test
  void splitsAccountSearchesUnderTheQueryLimit() {
    var accounts = java.util.stream.IntStream.range(0, 60).mapToObj(i -> "account_" + i).toList();
    var queries = XClient.accountQueries(accounts, "-is:retweet");
    assertThat(queries)
        .hasSizeGreaterThan(1)
        .allSatisfy(q -> assertThat(q.length()).isLessThanOrEqualTo(512));
    assertThat(String.join(" ", queries)).contains("from:account_0 ", "from:account_59)");
  }

  private static ScoopMatcher.Candidate candidate(String id, String title, Instant published) {
    var article =
        new Article(
            id,
            title,
            List.of("a", "b", "c"),
            "",
            "gadgets",
            null,
            null,
            null,
            published,
            published,
            List.of(new Source("g1", "https://g1.globo.com/x", null, null)),
            1,
            false,
            null,
            "normal",
            true,
            1,
            null,
            null,
            List.of(),
            null);
    return new ScoopMatcher.Candidate(article, RumorFilter.tokens(title));
  }
}
