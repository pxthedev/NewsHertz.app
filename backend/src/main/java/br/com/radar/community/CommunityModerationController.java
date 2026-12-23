package br.com.radar.community;

import jakarta.validation.constraints.Positive;
import java.util.List;
import org.springframework.http.HttpStatus;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.*;

/** Fila de moderação das publicações denunciadas: ocultar, restaurar ou apagar. */
@RestController
@RequestMapping("/v1/admin/community")
@PreAuthorize("hasRole('ADMIN')")
public class CommunityModerationController {
  private final CommunityRepository community;

  public CommunityModerationController(CommunityRepository community) {
    this.community = community;
  }

  @GetMapping("/reports")
  List<CommunityRepository.Report> reports() {
    return community.reports();
  }

  @PostMapping("/posts/{id}/hide")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void hide(@PathVariable @Positive long id) {
    community.hide(id);
  }

  @PostMapping("/posts/{id}/restore")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void restore(@PathVariable @Positive long id) {
    community.restore(id);
  }

  @DeleteMapping("/posts/{id}")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void remove(@PathVariable @Positive long id) {
    community.remove(id);
  }
}
