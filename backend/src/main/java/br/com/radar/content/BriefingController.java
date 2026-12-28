package br.com.radar.content;

import br.com.radar.auth.IdentityRepository;
import br.com.radar.common.ApiException;
import java.time.Duration;
import java.util.UUID;
import org.springframework.core.io.Resource;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;

/** Briefing do dia: {@code GET} só consulta; {@code POST} pede (o app chama ao tocar em ouvir). */
@RestController
@RequestMapping("/v1")
public class BriefingController {
  private final Briefing briefing;
  private final IdentityRepository identities;

  public BriefingController(Briefing briefing, IdentityRepository identities) {
    this.briefing = briefing;
    this.identities = identities;
  }

  @GetMapping("/me/briefing")
  Briefing.Status status(@AuthenticationPrincipal Jwt jwt) {
    return briefing.status(jwt.getSubject());
  }

  @PostMapping("/me/briefing")
  Briefing.Status request(@AuthenticationPrincipal Jwt jwt) {
    if (identities.user(jwt.getSubject()).getString("email") == null)
      throw new ApiException(
          HttpStatus.FORBIDDEN, "account_required", "Entre com uma conta para ouvir o briefing.");
    return briefing.request(jwt.getSubject());
  }

  /** Aberto porque o player não manda o login; o endereço é impossível de adivinhar. */
  @GetMapping("/briefings/{id}/audio.wav")
  ResponseEntity<Resource> audio(@PathVariable UUID id) {
    return briefing
        .wav(id)
        .map(
            wav ->
                ResponseEntity.ok()
                    .contentType(ArticleAudioController.WAV)
                    .cacheControl(CacheControl.maxAge(Duration.ofDays(1)).cachePrivate())
                    .eTag("\"" + id + "\"")
                    .header("Accept-Ranges", "bytes")
                    .header("X-Content-Type-Options", "nosniff")
                    .body(wav))
        .orElseGet(() -> ResponseEntity.notFound().build());
  }
}
