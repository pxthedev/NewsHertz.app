package br.com.radar.rumors;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import java.time.Instant;
import java.util.Map;
import org.springframework.http.HttpStatus;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.*;

/** Rotas de admin: coletar agora, conferir furos agora, confirmar ou descartar à mão. */
@Validated
@RestController
@RequestMapping("/v1/admin/rumors")
public class RumorAdminController {
  public record ConfirmRequest(@NotBlank @Pattern(regexp = "[a-z0-9-]{1,100}") String articleId) {}

  private final RumorRepository rumors;
  private final RumorArticles feed;
  private final RumorCollector collector;
  private final ScoopMatcher matcher;

  public RumorAdminController(
      RumorRepository rumors, RumorArticles feed, RumorCollector collector, ScoopMatcher matcher) {
    this.rumors = rumors;
    this.feed = feed;
    this.collector = collector;
    this.matcher = matcher;
  }

  @GetMapping
  RumorRepository.Page list(
      @RequestParam(required = false) @Pattern(regexp = RumorRepository.STATUS) String status,
      @RequestParam(required = false) String cursor,
      @RequestParam(defaultValue = "50") int limit) {
    return rumors.list(status, null, cursor, Math.max(1, Math.min(limit, 100)));
  }

  @PostMapping("/collect")
  RumorCollector.Stats collect() {
    return collector.run();
  }

  @PostMapping("/match")
  ScoopMatcher.Stats match() {
    return matcher.run();
  }

  @PostMapping("/{id}/confirm")
  RumorRepository.Rumor confirm(
      @PathVariable @Pattern(regexp = RumorRepository.ID) String id,
      @RequestBody @jakarta.validation.Valid ConfirmRequest body) {
    matcher.confirmManually(id, body.articleId());
    return rumors.find(id);
  }

  @PostMapping("/{id}/discard")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void discard(@PathVariable @Pattern(regexp = RumorRepository.ID) String id) {
    rumors.raw(id);
    rumors.merge(id, Map.of("status", RumorRepository.DISCARDED, "checkedAt", Instant.now()));
    feed.remove(id);
  }
}
