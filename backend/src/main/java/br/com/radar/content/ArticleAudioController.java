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
  private final AudioQuota quota;
  private final AudioPlaylist playlist;
  private final br.com.radar.user.UserRepository users;

  public ArticleAudioController(
      ContentRepository articles,
      ArticleAudio audio,
      AudioQuota quota,
      AudioPlaylist playlist,
      br.com.radar.user.UserRepository users) {
    this.articles = articles;
    this.audio = audio;
    this.quota = quota;
    this.playlist = playlist;
    this.users = users;
  }

  /** Quantas áudio-notícias a pessoa já usou hoje e o limite do plano dela. */
  @GetMapping("/v1/audio/usage")
  AudioQuota.Usage usage(
      @org.springframework.security.core.annotation.AuthenticationPrincipal
          org.springframework.security.oauth2.jwt.Jwt jwt) {
    return quota.usage(jwt.getSubject(), users.plan(jwt.getSubject()));
  }

  @GetMapping("/v1/articles/{id}/audio")
  ArticleAudio.Status status(@PathVariable String id) {
    return audio.status(published(id));
  }

  /** Texto completo que o app leu no site do veículo (opcional). */
  record AudioRequest(@jakarta.validation.constraints.Size(max = 60_000) String text) {}

  /**
   * Pede o áudio da matéria. Conta na cota diária do plano (cada matéria uma vez por dia) e, se ela
   * ainda não tinha áudio, no teto mensal de narrações; com o áudio desligado no servidor, não
   * conta.
   */
  @PostMapping("/v1/articles/{id}/audio")
  ArticleAudio.Status request(
      @org.springframework.security.core.annotation.AuthenticationPrincipal
          org.springframework.security.oauth2.jwt.Jwt jwt,
      @PathVariable String id,
      @org.springframework.web.bind.annotation.RequestBody(required = false)
          @jakarta.validation.Valid
          AudioRequest body) {
    var article = published(id);
    if (audio.enabled()) {
      String current = audio.status(article).status();
      boolean narration = !current.equals("ready") && !current.equals("generating");
      quota.charge(jwt.getSubject(), users.plan(jwt.getSubject()), article.id(), narration);
    }
    return audio.request(article, body == null ? null : body.text());
  }

  @GetMapping("/v1/me/playlist")
  java.util.Map<String, Object> playlist(
      @org.springframework.security.core.annotation.AuthenticationPrincipal
          org.springframework.security.oauth2.jwt.Jwt jwt) {
    return java.util.Map.of("items", playlist.items(jwt.getSubject()));
  }

  /**
   * Guarda a áudio-notícia na playlist e, se ela ainda não foi narrada, pede a narração (conta na
   * cota como em {@link #request}). O que já está na playlist com o áudio pronto não gasta nada.
   */
  @org.springframework.web.bind.annotation.PutMapping("/v1/me/playlist/{id}")
  ArticleAudio.Status addToPlaylist(
      @org.springframework.security.core.annotation.AuthenticationPrincipal
          org.springframework.security.oauth2.jwt.Jwt jwt,
      @PathVariable String id,
      @org.springframework.web.bind.annotation.RequestBody(required = false)
          @jakarta.validation.Valid
          AudioRequest body) {
    var article = published(id);
    String user = jwt.getSubject();
    boolean kept = playlist.contains(user, article.id());
    if (kept) {
      var current = audio.status(article);
      if (current.status().equals("ready") || current.status().equals("generating")) return current;
    } else {
      playlist.ensureRoom(user);
    }
    var status = request(jwt, id, body);
    if (!status.status().equals("unavailable")) playlist.add(user, article.id());
    return status;
  }

  @org.springframework.web.bind.annotation.DeleteMapping("/v1/me/playlist/{id}")
  @org.springframework.web.bind.annotation.ResponseStatus(HttpStatus.NO_CONTENT)
  void removeFromPlaylist(
      @org.springframework.security.core.annotation.AuthenticationPrincipal
          org.springframework.security.oauth2.jwt.Jwt jwt,
      @PathVariable String id) {
    playlist.remove(jwt.getSubject(), id);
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
