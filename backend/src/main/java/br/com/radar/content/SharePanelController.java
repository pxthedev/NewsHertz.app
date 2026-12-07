package br.com.radar.content;

import br.com.radar.common.ApiException;
import com.github.benmanes.caffeine.cache.Cache;
import com.github.benmanes.caffeine.cache.Caffeine;
import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.InetAddress;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.time.Instant;
import java.util.Locale;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import javax.imageio.ImageIO;
import javax.imageio.stream.MemoryCacheImageInputStream;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/**
 * Imagens públicas do painel da matéria: {@code /m/{id}/story.png} (1080×1920, Stories; {@code
 * ?style=photo|stats|sticker} escolhe o modelo, o sticker sai transparente) e {@code
 * /m/{id}/og.png} (1200×630, og:image da página compartilhada).
 */
@RestController
public class SharePanelController {
  private static final Logger LOG = LoggerFactory.getLogger(SharePanelController.class);
  static final CacheControl CACHE =
      CacheControl.maxAge(Duration.ofHours(1)).cachePublic().sMaxAge(Duration.ofHours(6));
  private static final int MAX_COVER_BYTES = 8 * 1024 * 1024;
  private static final int MAX_COVER_SIDE = 6000;

  private final ContentRepository articles;
  private final CoverLoader covers;
  // Renderizar segura uns 10 MB por imagem: limita para não apertar os 1 GB da Discloud.
  private final Semaphore rendering = new Semaphore(2);
  private final Cache<String, byte[]> cache =
      Caffeine.newBuilder()
          .maximumWeight(48L * 1024 * 1024)
          .<String, byte[]>weigher((key, value) -> value.length)
          .expireAfterWrite(Duration.ofMinutes(30))
          .build();

  @org.springframework.beans.factory.annotation.Autowired
  public SharePanelController(ContentRepository articles) {
    this(articles, SharePanelController::downloadCover);
  }

  SharePanelController(ContentRepository articles, CoverLoader covers) {
    this.articles = articles;
    this.covers = covers;
  }

  /** Baixa a capa; devolve null quando não dá (sem foto, formato que o ImageIO não lê etc.). */
  @FunctionalInterface
  interface CoverLoader {
    BufferedImage load(String url);
  }

  @GetMapping(value = "/m/{id}/story.png", produces = MediaType.IMAGE_PNG_VALUE)
  public ResponseEntity<byte[]> story(
      @PathVariable String id, @RequestParam(required = false) String style) {
    return image(id, SharePanel.Format.STORY, SharePanel.Style.of(style));
  }

  public ResponseEntity<byte[]> story(String id) {
    return story(id, null);
  }

  @GetMapping(value = "/m/{id}/og.png", produces = MediaType.IMAGE_PNG_VALUE)
  public ResponseEntity<byte[]> og(@PathVariable String id) {
    return image(id, SharePanel.Format.OG, SharePanel.Style.PHOTO);
  }

  private ResponseEntity<byte[]> image(
      String id, SharePanel.Format format, SharePanel.Style style) {
    if (!id.matches("[a-z0-9-]{1,100}")) return ResponseEntity.notFound().build();
    ContentModels.Article article;
    try {
      article = articles.find(id);
    } catch (ApiException error) {
      if (error.status == HttpStatus.NOT_FOUND) return ResponseEntity.notFound().build();
      throw error;
    }
    if (!article.confirmed() || article.publishedAt().isAfter(Instant.now()))
      return ResponseEntity.notFound().build();

    var content = SharePanel.Content.of(article);
    String key =
        id
            + ":"
            + format
            + ":"
            + style
            + ":"
            + Objects.hash(content, article.imageUrl(), article.imageFallbackUrl());
    byte[] png = cache.getIfPresent(key);
    if (png == null) {
      try {
        if (!rendering.tryAcquire(15, TimeUnit.SECONDS)) return busy();
      } catch (InterruptedException error) {
        Thread.currentThread().interrupt();
        return busy();
      }
      try {
        png = cache.getIfPresent(key);
        if (png == null) {
          BufferedImage cover =
              style == SharePanel.Style.STICKER ? null : covers.load(article.imageUrl());
          if (cover == null
              && style != SharePanel.Style.STICKER
              && article.imageFallbackUrl() != null)
            cover = covers.load(article.imageFallbackUrl());
          png = SharePanel.png(content, cover, format, style);
          cache.put(key, png);
        }
      } catch (RuntimeException | LinkageError | java.awt.AWTError error) {
        // Ex.: JRE sem a parte nativa de fontes. Sem painel, a capa original ainda serve.
        LOG.warn("Não foi possível desenhar o painel de {}: {}", id, error.toString());
        if (article.imageUrl() != null && safeUrl(article.imageUrl()) != null)
          return ResponseEntity.status(HttpStatus.FOUND)
              .location(URI.create(article.imageUrl()))
              .build();
        return busy();
      } finally {
        rendering.release();
      }
    }
    return ResponseEntity.ok()
        .contentType(MediaType.IMAGE_PNG)
        .cacheControl(CACHE)
        .header("X-Content-Type-Options", "nosniff")
        .body(png);
  }

  private static ResponseEntity<byte[]> busy() {
    return ResponseEntity.status(HttpStatus.SERVICE_UNAVAILABLE)
        .header("Retry-After", "30")
        .cacheControl(CacheControl.noStore())
        .build();
  }

  // ---------------------------------------------------------------- capa

  private static final HttpClient HTTP =
      HttpClient.newBuilder()
          .connectTimeout(Duration.ofSeconds(4))
          .followRedirects(HttpClient.Redirect.NEVER)
          .build();

  /** Só http(s) com domínio público: a URL vem do feed e não pode apontar para a rede interna. */
  static URI safeUrl(String value) {
    if (value == null || value.isBlank()) return null;
    try {
      URI uri = URI.create(value.strip());
      String scheme = uri.getScheme() == null ? "" : uri.getScheme().toLowerCase(Locale.ROOT);
      if (!Set.of("http", "https").contains(scheme)
          || uri.getHost() == null
          || uri.getUserInfo() != null) return null;
      return uri;
    } catch (IllegalArgumentException error) {
      return null;
    }
  }

  private static boolean publicHost(URI uri) {
    try {
      for (InetAddress address : InetAddress.getAllByName(uri.getHost()))
        if (address.isAnyLocalAddress()
            || address.isLoopbackAddress()
            || address.isLinkLocalAddress()
            || address.isSiteLocalAddress()
            || address.isMulticastAddress()
            || (address.getAddress().length == 16 && (address.getAddress()[0] & 0xfe) == 0xfc))
          return false;
      return true;
    } catch (IOException error) {
      return false;
    }
  }

  static BufferedImage downloadCover(String url) {
    URI uri = safeUrl(url);
    try {
      for (int hop = 0; uri != null && hop < 4; hop++) {
        if (!publicHost(uri)) return null;
        HttpResponse<InputStream> response =
            HTTP.send(
                HttpRequest.newBuilder(uri)
                    .timeout(Duration.ofSeconds(6))
                    .header("User-Agent", "NewsHertz-share/1.0")
                    .header("Accept", "image/jpeg,image/png,image/gif,image/*;q=0.5")
                    .GET()
                    .build(),
                HttpResponse.BodyHandlers.ofInputStream());
        try (InputStream body = response.body()) {
          int status = response.statusCode();
          if (status >= 300 && status < 400) {
            uri =
                response
                    .headers()
                    .firstValue("Location")
                    .map(location -> safeUrl(response.uri().resolve(location).toString()))
                    .orElse(null);
            continue;
          }
          if (status != 200) return null;
          byte[] bytes = body.readNBytes(MAX_COVER_BYTES + 1);
          return bytes.length > MAX_COVER_BYTES ? null : decode(bytes);
        }
      }
    } catch (IOException | RuntimeException error) {
      LOG.debug("Capa indisponível ({}): {}", url, error.toString());
    } catch (InterruptedException error) {
      Thread.currentThread().interrupt();
    }
    return null;
  }

  /** Lê a imagem conferindo o tamanho antes, para uma foto gigante não estourar a memória. */
  static BufferedImage decode(byte[] bytes) throws IOException {
    try (var input = new MemoryCacheImageInputStream(new ByteArrayInputStream(bytes))) {
      var readers = ImageIO.getImageReaders(input);
      if (!readers.hasNext()) return null;
      var reader = readers.next();
      try {
        reader.setInput(input, true, true);
        int width = reader.getWidth(0);
        int height = reader.getHeight(0);
        if (width < 1 || height < 1 || width > MAX_COVER_SIDE || height > MAX_COVER_SIDE)
          return null;
        return reader.read(0);
      } finally {
        reader.dispose();
      }
    }
  }
}
