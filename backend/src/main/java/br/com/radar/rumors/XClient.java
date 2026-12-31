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
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.stream.Collectors;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

/**
 * Busca recente da API v2 do X (https://docs.x.com/x-api/posts/search-recent-posts).
 *
 * <p>Usa o Bearer Token do app (X_BEARER_TOKEN). A busca recente cobre os últimos 7 dias e é
 * cobrada por post lido no plano pago do X, por isso o coletor limita quantos posts pede por
 * rodada.
 */
@Component
public class XClient {
  /** Falha na chamada ao X; a rodada seguinte tenta de novo. */
  public static class Failure extends RuntimeException {
    Failure(String message) {
      super(message, null, false, false);
    }
  }

  public record Author(String id, String username, String name, boolean verified, String image) {}

  /** Foto, vídeo ou GIF do post. {@code url} é a foto ou a miniatura do vídeo. */
  public record Media(String type, String url, String altText) {
    public boolean photo() {
      return "photo".equals(type);
    }
  }

  public record Post(
      String id,
      String text,
      Instant createdAt,
      String lang,
      Author author,
      long likes,
      long reposts,
      long replies,
      long quotes,
      List<Media> media,
      String url) {}

  public record SearchResult(List<Post> posts, String newestId) {}

  static final String SEARCH = "https://api.x.com/2/tweets/search/recent";

  private final HttpClient client =
      HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
  private final ObjectMapper json;
  private final String token;
  private final String baseUrl;

  public XClient(
      ObjectMapper json,
      @Value("${radar.rumors.x.bearer-token:}") String token,
      @Value("${radar.rumors.x.search-url:" + SEARCH + "}") String baseUrl) {
    this.json = json;
    this.token = token.strip();
    this.baseUrl = baseUrl;
  }

  public boolean configured() {
    return !token.isBlank();
  }

  /** Posts mais novos que {@code sinceId} (ou dos últimos 7 dias, se nulo) para a busca dada. */
  public SearchResult search(String query, String sinceId, int maxResults) {
    if (!configured()) throw new Failure("not_configured");
    var params = new LinkedHashMap<String, String>();
    params.put("query", query);
    params.put("max_results", String.valueOf(Math.max(10, Math.min(maxResults, 100))));
    params.put("tweet.fields", "created_at,lang,public_metrics,author_id,note_tweet,attachments");
    params.put("expansions", "author_id,attachments.media_keys");
    params.put("media.fields", "type,url,preview_image_url,alt_text");
    params.put("user.fields", "username,name,verified,profile_image_url");
    if (sinceId != null && sinceId.matches("\\d{1,30}")) params.put("since_id", sinceId);
    String url =
        baseUrl
            + "?"
            + params.entrySet().stream()
                .map(
                    e -> e.getKey() + "=" + URLEncoder.encode(e.getValue(), StandardCharsets.UTF_8))
                .collect(Collectors.joining("&"));
    try {
      var request =
          HttpRequest.newBuilder(URI.create(url))
              .timeout(Duration.ofSeconds(20))
              .header("Authorization", "Bearer " + token)
              .header("Accept", "application/json")
              .GET()
              .build();
      var response = client.send(request, HttpResponse.BodyHandlers.ofString());
      if (response.statusCode() == 429) throw new Failure("x_rate_limited");
      if (response.statusCode() / 100 != 2) throw new Failure("x_http_" + response.statusCode());
      return parse(json.readTree(response.body()));
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new Failure("interrupted");
    } catch (java.io.IOException e) {
      throw new Failure("x_io");
    }
  }

  static SearchResult parse(JsonNode root) {
    var authors = new HashMap<String, Author>();
    for (JsonNode user : root.path("includes").path("users")) {
      authors.put(
          user.path("id").asText(),
          new Author(
              user.path("id").asText(),
              user.path("username").asText(),
              user.path("name").asText(),
              user.path("verified").asBoolean(false),
              user.path("profile_image_url").asText(null)));
    }
    var media = new HashMap<String, Media>();
    for (JsonNode m : root.path("includes").path("media")) {
      String url = m.path("url").asText("");
      if (url.isBlank()) url = m.path("preview_image_url").asText("");
      if (url.isBlank()) continue;
      media.put(
          m.path("media_key").asText(),
          new Media(m.path("type").asText(""), url, m.path("alt_text").asText(null)));
    }
    var posts = new ArrayList<Post>();
    for (JsonNode tweet : root.path("data")) {
      var author = authors.get(tweet.path("author_id").asText());
      if (author == null || author.username().isBlank()) continue;
      String text = tweet.path("note_tweet").path("text").asText("");
      if (text.isBlank()) text = tweet.path("text").asText("");
      Instant created;
      try {
        created = Instant.parse(tweet.path("created_at").asText());
      } catch (Exception e) {
        continue;
      }
      var metrics = tweet.path("public_metrics");
      var attached = new ArrayList<Media>();
      for (JsonNode key : tweet.path("attachments").path("media_keys")) {
        var m = media.get(key.asText());
        if (m != null) attached.add(m);
      }
      posts.add(
          new Post(
              tweet.path("id").asText(),
              text,
              created,
              tweet.path("lang").asText(""),
              author,
              metrics.path("like_count").asLong(0),
              metrics.path("retweet_count").asLong(0),
              metrics.path("reply_count").asLong(0),
              metrics.path("quote_count").asLong(0),
              List.copyOf(attached),
              Network.X.profile(author.username()) + "/status/" + tweet.path("id").asText()));
    }
    String newest = root.path("meta").path("newest_id").asText(null);
    return new SearchResult(posts, newest);
  }

  /**
   * Monta buscas "from:conta" que cabem no limite de 512 caracteres da busca recente, separando as
   * contas em grupos.
   */
  static List<String> accountQueries(List<String> accounts, String suffix) {
    var queries = new ArrayList<String>();
    var group = new ArrayList<String>();
    for (String account : accounts) {
      group.add("from:" + account);
      String query = "(" + String.join(" OR ", group) + ") " + suffix;
      if (query.length() > 512 && group.size() > 1) {
        group.removeLast();
        queries.add("(" + String.join(" OR ", group) + ") " + suffix);
        group.clear();
        group.add("from:" + account);
      }
    }
    if (!group.isEmpty()) queries.add("(" + String.join(" OR ", group) + ") " + suffix);
    return queries;
  }
}
