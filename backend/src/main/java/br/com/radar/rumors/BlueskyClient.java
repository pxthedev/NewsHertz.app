package br.com.radar.rumors;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

/**
 * API pública do Bluesky (https://docs.bsky.app/docs/api/app-bsky-feed-get-author-feed): grátis e
 * sem chave. Lê os posts recentes de uma conta, sem respostas nem reposts.
 */
@Component
public class BlueskyClient {
  /** Falha na chamada ao Bluesky; a rodada seguinte tenta de novo. */
  public static class Failure extends RuntimeException {
    Failure(String message) {
      super(message, null, false, false);
    }
  }

  static final String BASE = "https://public.api.bsky.app";

  /**
   * Avisos que deixam o post de fora: conteúdo adulto ou removido e, com {@code
   * !no-unauthenticated}, a escolha do autor de não aparecer fora do Bluesky.
   */
  private static final Set<String> BLOCKED =
      Set.of(
          "!no-unauthenticated",
          "!hide",
          "!warn",
          "!takedown",
          "porn",
          "sexual",
          "nudity",
          "graphic-media",
          "spam",
          "impersonation");

  private final HttpClient client =
      HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
  private final ObjectMapper json;
  private final String baseUrl;

  public BlueskyClient(
      ObjectMapper json, @Value("${radar.rumors.bluesky.base-url:" + BASE + "}") String baseUrl) {
    this.json = json;
    this.baseUrl = baseUrl;
  }

  /** Página que um post divulga, com o título e a descrição do cartão. */
  public record Link(String url, String title, String description, Instant postedAt) {}

  /** Últimos posts da conta (nome de usuário completo, como {@code tomwarren.co.uk}). */
  public List<XClient.Post> posts(String handle, int limit) {
    return parse(feed(handle, limit));
  }

  /** Links que a conta publicou, para os veículos que postam as matérias lá. */
  public List<Link> links(String handle, int limit) {
    return parseLinks(feed(handle, limit));
  }

  private JsonNode feed(String handle, int limit) {
    String url =
        baseUrl
            + "/xrpc/app.bsky.feed.getAuthorFeed?filter=posts_no_replies&limit="
            + Math.max(1, Math.min(limit, 100))
            + "&actor="
            + URLEncoder.encode(handle, StandardCharsets.UTF_8);
    try {
      var request =
          HttpRequest.newBuilder(URI.create(url))
              .timeout(Duration.ofSeconds(20))
              .header("Accept", "application/json")
              .GET()
              .build();
      var response = client.send(request, HttpResponse.BodyHandlers.ofString());
      if (response.statusCode() == 429) throw new Failure("bluesky_rate_limited");
      if (response.statusCode() / 100 != 2)
        throw new Failure("bluesky_http_" + response.statusCode());
      return json.readTree(response.body());
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new Failure("interrupted");
    } catch (java.io.IOException e) {
      throw new Failure("bluesky_io");
    }
  }

  static List<Link> parseLinks(JsonNode root) {
    var links = new ArrayList<Link>();
    for (JsonNode item : root.path("feed")) {
      var post = item.path("post");
      if (item.hasNonNull("reason") || blocked(post) || blocked(post.path("author"))) continue;
      var card = post.path("embed").path("external");
      String title = card.path("title").asText("").strip();
      String url = card.path("uri").asText("");
      var posted = postedAt(post);
      if (title.isEmpty() || !url.startsWith("https://") || posted == null) continue;
      links.add(new Link(url, title, card.path("description").asText(""), posted));
    }
    return links;
  }

  /**
   * Quem posta escolhe a data de criação; a de indexação impede um post "do futuro". Null quando a
   * data não dá para ler.
   */
  private static Instant postedAt(JsonNode post) {
    try {
      var created = Instant.parse(post.path("record").path("createdAt").asText());
      var indexed = Instant.parse(post.path("indexedAt").asText());
      return created.isAfter(indexed) ? indexed : created;
    } catch (java.time.DateTimeException e) {
      return null;
    }
  }

  static List<XClient.Post> parse(JsonNode root) {
    var posts = new ArrayList<XClient.Post>();
    for (JsonNode item : root.path("feed")) {
      // reason: repost ou post fixado, que aparecem fora de ordem.
      if (item.hasNonNull("reason")) continue;
      var post = item.path("post");
      var author = post.path("author");
      var record = post.path("record");
      if (blocked(post) || blocked(author)) continue;
      String uri = post.path("uri").asText("");
      String handle = author.path("handle").asText("");
      String key = uri.substring(uri.lastIndexOf('/') + 1);
      String text = text(record);
      if (text.isBlank()
          || !uri.startsWith("at://")
          || !key.matches("[a-z0-9]{1,20}")
          || !handle.matches("[A-Za-z0-9.-]{3,253}")) continue;
      var created = postedAt(post);
      if (created == null) continue;
      posts.add(
          new XClient.Post(
              uri,
              text,
              created,
              record.path("langs").path(0).asText(""),
              new XClient.Author(
                  author.path("did").asText(),
                  handle,
                  author.path("displayName").asText(handle),
                  "valid".equals(author.path("verification").path("verifiedStatus").asText()),
                  author.path("avatar").asText(null)),
              post.path("likeCount").asLong(0),
              post.path("repostCount").asLong(0),
              post.path("replyCount").asLong(0),
              post.path("quoteCount").asLong(0),
              media(post.path("embed")),
              Network.BLUESKY.profile(handle) + "/post/" + key));
    }
    return posts;
  }

  private static boolean blocked(JsonNode node) {
    for (JsonNode label : node.path("labels"))
      if (BLOCKED.contains(label.path("val").asText())) return true;
    return false;
  }

  /**
   * Texto com os links por extenso: o Bluesky mostra "site.com/noti..." e guarda o endereço à
   * parte, em posições contadas em bytes.
   */
  private static String text(JsonNode record) {
    byte[] bytes = record.path("text").asText("").getBytes(StandardCharsets.UTF_8);
    record Link(int start, int end, String uri) {}
    var links = new ArrayList<Link>();
    for (JsonNode facet : record.path("facets")) {
      int start = facet.path("index").path("byteStart").asInt(-1);
      int end = facet.path("index").path("byteEnd").asInt(-1);
      if (start < 0 || end <= start || end > bytes.length) continue;
      for (JsonNode feature : facet.path("features")) {
        String uri = feature.path("uri").asText("");
        if (uri.matches("https?://\\S+")) {
          links.add(new Link(start, end, uri));
          break;
        }
      }
    }
    links.sort(java.util.Comparator.comparingInt(Link::start));
    var out = new StringBuilder();
    int from = 0;
    for (var link : links) {
      if (link.start() < from) continue;
      out.append(new String(bytes, from, link.start() - from, StandardCharsets.UTF_8));
      out.append(link.uri());
      from = link.end();
    }
    return out.append(new String(bytes, from, bytes.length - from, StandardCharsets.UTF_8))
        .toString();
  }

  /** Fotos, miniatura do vídeo ou imagem do link; em post que cita outro, a mídia vem dentro. */
  private static List<XClient.Media> media(JsonNode embed) {
    if (embed.path("media").isObject()) embed = embed.path("media");
    var media = new ArrayList<XClient.Media>();
    for (JsonNode image : embed.path("images"))
      if (image.hasNonNull("fullsize"))
        media.add(
            new XClient.Media(
                "photo", image.path("fullsize").asText(), image.path("alt").asText(null)));
    if (embed.hasNonNull("thumbnail"))
      media.add(
          new XClient.Media(
              "video", embed.path("thumbnail").asText(), embed.path("alt").asText(null)));
    if (embed.path("external").hasNonNull("thumb"))
      media.add(new XClient.Media("link", embed.path("external").path("thumb").asText(), null));
    return List.copyOf(media);
  }
}
