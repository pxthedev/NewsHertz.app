package br.com.radar.content;

import static br.com.radar.content.ContentModels.*;

import br.com.radar.common.ApiException;
import java.time.*;
import java.util.*;
import org.springframework.stereotype.Service;

@Service
public class ContentService {
  public static final ZoneId ZONE = ZoneId.of("America/Sao_Paulo");
  static final String BIG_TECHS = "bigtech";

  private final ContentRepository repo;
  private final ContentAnalyticsRepository analytics;
  private final ContentCache cache;

  public ContentService(
      ContentRepository repo, ContentAnalyticsRepository analytics, ContentCache cache) {
    this.repo = repo;
    this.analytics = analytics;
    this.cache = cache;
  }

  public static Instant startToday() {
    return LocalDate.now(ZONE).atStartOfDay(ZONE).toInstant();
  }

  public Map<String, Object> home(boolean rumors, List<String> topics) {
    var key = new TreeSet<>(topics);
    Article hero =
        cache.get(
            "hero:" + rumors + ":" + key,
            () -> {
              String id = analytics.heroId(rumors, topics);
              return id == null ? null : repo.find(id);
            });
    var result =
        new LinkedHashMap<>(
            cache.<Map<String, Object>>get("home:" + rumors, () -> analytics.home(rumors)));
    result.put("hero", hero);
    return result;
  }

  public Map<String, Object> topic(
      String user, String category, String company, String cursor, boolean rumors) {
    if (!category.matches(ContentModels.CATEGORY)) throw ApiException.missing();
    var result =
        new LinkedHashMap<>(
            cache.<Map<String, Object>>get(
                "topic:" + category + ":" + rumors, () -> analytics.topic(category, rumors)));
    // Em Big Techs, escolher uma empresa traz tudo sobre ela: Nvidia sai muito em Chips e OpenAI em
    // IA. Nos outros tópicos, o filtro continua dentro do assunto.
    boolean everywhere = category.equals(BIG_TECHS) && company != null && !company.isBlank();
    result.put(
        "feed",
        repo.feed(
            user, "for-you", rumors, everywhere ? null : category, company, cursor, 20, List.of()));
    return result;
  }

  public Map<String, Object> explore() {
    return cache.get(
        "explore", () -> Map.of("topics", analytics.topics(), "people", analytics.people()));
  }

  public Map<String, Object> search(String q, boolean rumors) {
    if (q.isBlank()) return Map.of("articles", List.of(), "people", List.of());
    var articles = repo.search(q.trim(), rumors);
    var result = new LinkedHashMap<String, Object>();
    result.put("articles", articles);
    result.put(
        "people",
        articles.stream()
            .flatMap(a -> a.entities().stream())
            .filter(e -> e.type().equals("person"))
            .distinct()
            .map(e -> Map.of("id", e.id(), "name", e.name()))
            .toList());
    articles.stream()
        .flatMap(a -> a.entities().stream())
        .filter(e -> e.name().toLowerCase(Locale.ROOT).contains(q.trim().toLowerCase(Locale.ROOT)))
        .findFirst()
        .ifPresent(
            e -> {
              var entity =
                  new LinkedHashMap<String, Object>(analytics.entityCounts(e.id(), rumors));
              entity.put("id", e.id());
              entity.put("name", e.name());
              entity.put("type", e.type());
              result.put("entity", entity);
            });
    return result;
  }
}
