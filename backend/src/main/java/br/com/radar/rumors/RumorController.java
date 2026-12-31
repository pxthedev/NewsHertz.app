package br.com.radar.rumors;

import br.com.radar.content.ContentModels;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.Pattern;
import java.util.List;
import java.util.Map;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.*;

/**
 * Rumores de tecnologia vindos do X e do Bluesky. {@code status=rumor} são os ainda não
 * confirmados; {@code status=furo} os que uma matéria confirmou depois. Sem status, a lista traz os
 * dois.
 */
@Validated
@RestController
@RequestMapping("/v1/rumors")
public class RumorController {
  private final RumorRepository rumors;

  public RumorController(RumorRepository rumors) {
    this.rumors = rumors;
  }

  @GetMapping
  RumorRepository.Page list(
      @RequestParam(required = false) @Pattern(regexp = "rumor|furo") String status,
      @RequestParam(required = false) @Pattern(regexp = ContentModels.CATEGORY) String category,
      @RequestParam(required = false) String cursor,
      @RequestParam(defaultValue = "20") @Min(1) @Max(100) int limit) {
    return rumors.list(status, category, cursor, limit);
  }

  /** Placar das fontes: quais contas mais anteciparam notícias que depois saíram. */
  @GetMapping("/sources")
  Map<String, List<RumorRepository.SourceScore>> sources(
      @RequestParam(defaultValue = "90") @Min(7) @Max(365) int days,
      @RequestParam(defaultValue = "3") @Min(1) @Max(100) int minRumors) {
    return Map.of("items", rumors.sources(days, minRumors));
  }

  @GetMapping("/{id}")
  RumorRepository.Rumor get(@PathVariable @Pattern(regexp = RumorRepository.ID) String id) {
    var rumor = rumors.find(id);
    if (RumorRepository.DISCARDED.equals(rumor.status()))
      throw br.com.radar.common.ApiException.missing();
    return rumor;
  }
}
