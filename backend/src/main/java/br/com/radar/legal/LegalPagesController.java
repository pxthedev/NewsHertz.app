package br.com.radar.legal;

import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import org.springframework.core.io.ClassPathResource;
import org.springframework.http.CacheControl;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * Páginas públicas exigidas pela App Store: Política de Privacidade, Termos de Uso e Suporte. O
 * HTML fica em {@code resources/legal} e é lido uma vez, na inicialização.
 */
@RestController
public class LegalPagesController {
  static final String HTML = "text/html;charset=UTF-8";

  private final String privacy = load("privacidade");
  private final String terms = load("termos");
  private final String support = load("suporte");

  @GetMapping(value = "/privacidade", produces = HTML)
  ResponseEntity<String> privacy() {
    return page(privacy);
  }

  @GetMapping(value = "/termos", produces = HTML)
  ResponseEntity<String> terms() {
    return page(terms);
  }

  @GetMapping(value = "/suporte", produces = HTML)
  ResponseEntity<String> support() {
    return page(support);
  }

  private static ResponseEntity<String> page(String html) {
    return ResponseEntity.ok()
        .cacheControl(CacheControl.maxAge(Duration.ofHours(1)).cachePublic())
        .contentType(MediaType.parseMediaType(HTML))
        .body(html);
  }

  private static String load(String name) {
    try (var input = new ClassPathResource("legal/" + name + ".html").getInputStream()) {
      return new String(input.readAllBytes(), StandardCharsets.UTF_8);
    } catch (IOException e) {
      throw new UncheckedIOException("Página legal ausente: " + name, e);
    }
  }
}
