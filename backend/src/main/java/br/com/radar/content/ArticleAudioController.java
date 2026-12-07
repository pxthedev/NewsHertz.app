package br.com.radar.content;

import br.com.radar.common.ApiException;
import java.time.Duration;
import java.time.Instant;
import org.springframework.core.io.ByteArrayResource;
import org.springframework.core.io.Resource;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * Áudio-notícia. {@code GET /v1/articles/{id}/audio} só consulta; {@code POST} pede a geração. O
 * arquivo fica em {@code /m/{id}/audio.wav}, público como a página da matéria, com suporte a Range
 * (o player do iOS exige para avançar e voltar).
 */
@RestController
public class ArticleAudioController {
  static final MediaType WAV = MediaType.parseMediaType("audio/wav");

  private final ContentRepository articles;
  private final ArticleAudio audio;

  public ArticleAudioController(ContentRepository articles, ArticleAudio audio) {
    this.articles = articles;
    this.audio = audio;
  }

  @GetMapping("/v1/articles/{id}/audio")
  ArticleAudio.Status status(@PathVariable String id) {
    return audio.status(published(id));
  }

  /** Texto completo que o app leu no site do veículo (opcional). */
  record AudioRequest(@jakarta.validation.constraints.Size(max = 60_000) String text) {}

  @PostMapping("/v1/articles/{id}/audio")
  ArticleAudio.Status request(
      @PathVariable String id,
      @org.springframework.web.bind.annotation.RequestBody(required = false)
          @jakarta.validation.Valid
          AudioRequest body) {
    return audio.request(published(id), body == null ? null : body.text());
  }

  @GetMapping("/m/{id}/audio.wav")
  ResponseEntity<Resource> file(@PathVariable String id) {
    if (!id.matches("[a-z0-9-]{1,100}")) return ResponseEntity.notFound().build();
    ContentModels.Article article;
    try {
      article = published(id);
    } catch (ApiException error) {
      if (error.status == HttpStatus.NOT_FOUND) return ResponseEntity.notFound().build();
      throw error;
    }
    return audio
        .audio(article)
        .<ResponseEntity<Resource>>map(
            ready ->
                ResponseEntity.ok()
                    .contentType(WAV)
                    .cacheControl(CacheControl.maxAge(Duration.ofDays(7)).cachePublic())
                    .eTag("\"" + ready.hash().substring(0, 16) + "\"")
                    .header("Accept-Ranges", "bytes")
                    .header("X-Content-Type-Options", "nosniff")
                    .body(new ByteArrayResource(ready.wav())))
        .orElseGet(() -> ResponseEntity.notFound().build());
  }

  private ContentModels.Article published(String id) {
    if (!id.matches("[a-z0-9-]{1,100}")) throw ApiException.missing();
    var article = articles.find(id);
    if (!article.confirmed() || article.publishedAt().isAfter(Instant.now()))
      throw ApiException.missing();
    return article;
  }
}
