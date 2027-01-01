package br.com.radar.ingestion;

import br.com.radar.content.ContentModels.Video;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.IOException;
import java.net.URI;
import java.net.http.*;
import java.time.Duration;
import java.util.Optional;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

/**
 * Confirma no oEmbed público do YouTube (sem chave) que o vídeo existe e que o canal permite
 * incorporá-lo, e pega o título e o canal para o crédito e para saber se é do assunto.
 */
@Component
public class YouTubeVideos {
  static final String BASE = "https://www.youtube.com";

  private final HttpClient client =
      HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
  private final ObjectMapper json;
  private final String baseUrl;

  public YouTubeVideos(
      ObjectMapper json, @Value("${radar.ingestion.youtube-url:" + BASE + "}") String baseUrl) {
    this.json = json;
    this.baseUrl = baseUrl;
  }

  /**
   * Vazio quando o vídeo foi removido, é privado, não pode ser incorporado ou é de outro assunto.
   *
   * @throws IOException quando o YouTube não respondeu; vale tentar depois
   */
  public Optional<Video> confirm(ArticleVideos.Found found) throws IOException {
    var video = found.video();
    var request =
        HttpRequest.newBuilder(
                URI.create(
                    baseUrl
                        + "/oembed?format=json&url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3D"
                        + video.id()))
            .timeout(Duration.ofSeconds(10))
            .header("Accept", "application/json")
            .GET()
            .build();
    HttpResponse<String> response;
    try {
      response = client.send(request, HttpResponse.BodyHandlers.ofString());
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new IOException("interrompido", e);
    }
    int status = response.statusCode();
    if (status == 429 || status >= 500) throw new IOException("YouTube retornou status " + status);
    if (status != 200) return Optional.empty();
    var info = json.readTree(response.body());
    String title = info.path("title").asText("").strip();
    String channel = info.path("author_name").asText("").strip();
    if (!found.matches(title)) return Optional.empty();
    return Optional.of(
        new Video(
            video.provider(),
            video.id(),
            video.url(),
            title.isEmpty() ? null : ArticleVideos.shorten(title),
            channel.isEmpty() ? null : channel.substring(0, Math.min(channel.length(), 100))));
  }
}
