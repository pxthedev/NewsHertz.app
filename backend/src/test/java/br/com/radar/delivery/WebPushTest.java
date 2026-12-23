package br.com.radar.delivery;

import static org.assertj.core.api.Assertions.*;

import br.com.radar.content.ContentModels.*;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.net.URI;
import java.security.*;
import java.time.*;
import java.util.*;
import java.util.stream.IntStream;
import org.junit.jupiter.api.Test;

class WebPushTest {
  // Exemplo oficial da RFC 8291, apêndice A.
  static final String SENDER_PUBLIC =
      "BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8";
  static final String SENDER_PRIVATE = "yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw";
  static final String RECEIVER_PUBLIC =
      "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4";

  static final Instant NOW = Instant.parse("2026-12-23T12:00:00Z");

  @Test
  void encryptsLikeTheRfcExample() throws Exception {
    var sender =
        new KeyPair(
            WebPushClient.publicKey(WebPushClient.decode(SENDER_PUBLIC)),
            WebPushClient.privateKey(WebPushClient.decode(SENDER_PRIVATE)));
    byte[] body =
        WebPushClient.encrypt(
            new WebPushClient.Subscription(
                "https://web.push.apple.com/x", RECEIVER_PUBLIC, "BTBZMqHH6r4Tts7J_aSIgg"),
            "When I grow up, I want to be a watermelon".getBytes(),
            sender,
            WebPushClient.decode("DGv6ra1nlYgDCS1FRnbzlw"));
    assertThat(Base64.getUrlEncoder().withoutPadding().encodeToString(body))
        .isEqualTo(
            "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLoc"
                + "InmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyou"
                + "BWLVWGNWQexSgSxsj_Qulcy4a-fN");
  }

  @Test
  void signsVapidTokenForTheEndpointOrigin() throws Exception {
    var mapper = new ObjectMapper();
    var client =
        new WebPushClient(mapper, SENDER_PUBLIC, SENDER_PRIVATE, "https://example.com/suporte");
    String[] parts = client.token(URI.create("https://web.push.apple.com/abc"), NOW).split("\\.");
    var claims = mapper.readTree(Base64.getUrlDecoder().decode(parts[1]));
    assertThat(claims.get("aud").asText()).isEqualTo("https://web.push.apple.com");
    assertThat(claims.get("sub").asText()).isEqualTo("https://example.com/suporte");
    assertThat(claims.get("exp").asLong())
        .isBetween(NOW.getEpochSecond(), NOW.plus(Duration.ofHours(24)).getEpochSecond());
    var signature = Signature.getInstance("SHA256withECDSAinP1363Format");
    signature.initVerify(WebPushClient.publicKey(WebPushClient.decode(SENDER_PUBLIC)));
    signature.update((parts[0] + "." + parts[1]).getBytes());
    assertThat(signature.verify(Base64.getUrlDecoder().decode(parts[2]))).isTrue();
  }

  @Test
  void staysOffWithoutKeysAndRejectsBrokenPairs() {
    var mapper = new ObjectMapper();
    var off = new WebPushClient(mapper, "", "", "");
    assertThat(off.configured()).isFalse();
    assertThat(off.publicKey()).isEmpty();
    assertThatIllegalArgumentException()
        .isThrownBy(() -> new WebPushClient(mapper, SENDER_PUBLIC, "", ""));
    assertThatIllegalArgumentException()
        .isThrownBy(() -> new WebPushClient(mapper, RECEIVER_PUBLIC, SENDER_PRIVATE, ""));
  }

  @Test
  void onlyCallsKnownPushServers() {
    assertThat(
            List.of(
                "https://web.push.apple.com/abc",
                "https://fcm.googleapis.com/fcm/send/abc",
                "https://updates.push.services.mozilla.com/wpush/v2/abc",
                "https://wns2-by3p.notify.windows.com/w/?token=abc"))
        .allMatch(WebPushClient::allowed);
    assertThat(
            Arrays.asList(
                null,
                "http://web.push.apple.com/abc",
                "https://web.push.apple.com:8443/abc",
                "https://web.push.apple.com@127.0.0.1/abc",
                "https://evilpush.apple.com.example.com/abc",
                "https://fakefcm.googleapis.com.br/abc",
                "https://localhost/abc",
                "não é url"))
        .noneMatch(WebPushClient::allowed);
  }

  @Test
  void firstRoundOnlyRemembersTheFeed() {
    var feed = List.of(article("b", NOW), article("a", NOW));
    assertThat(WebPushNews.fresh(feed, null, NOW)).isEmpty();
    assertThat(WebPushNews.remember(feed, null)).containsExactly("b", "a");
  }

  @Test
  void announcesOnlyRecentUnseenArticles() {
    var feed =
        List.of(
            article("nova", NOW),
            article("vista", NOW),
            article("antiga", NOW.minus(Duration.ofDays(2))));
    assertThat(WebPushNews.fresh(feed, List.of("vista"), NOW))
        .extracting(Article::id)
        .containsExactly("nova");
  }

  @Test
  void limitsEachRoundAndSummarizesTheRest() {
    var fresh = IntStream.range(0, 5).mapToObj(i -> article("m" + i, NOW)).toList();
    var messages = WebPushNews.messages(fresh);
    assertThat(messages).hasSize(4);
    assertThat(messages.getFirst()).containsEntry("articleId", "m0");
    assertThat(messages.getLast())
        .doesNotContainKey("articleId")
        .containsEntry("body", "Mais 2 notícias novas nos seus tópicos");
    assertThat(WebPushNews.messages(fresh.subList(0, 3))).hasSize(3);
  }

  static Article article(String id, Instant at) {
    return new Article(
        id,
        "Título " + id,
        List.of("a", "b", "c"),
        "texto",
        "chips",
        null,
        null,
        null,
        at,
        at,
        List.of(new Source("Fonte", "https://example.com", null, null)),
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
  }
}
