package br.com.radar.rumors;

import static br.com.radar.common.PostgresStore.*;

import br.com.radar.common.ApiException;
import br.com.radar.common.PostgresStore;
import br.com.radar.common.PostgresStore.DocumentSnapshot;
import br.com.radar.common.PostgresStore.Query;
import br.com.radar.content.ContentModels.Article;
import br.com.radar.content.ContentRepository;
import br.com.radar.ingestion.TechFeeds;
import java.time.Duration;
import java.time.Instant;
import java.util.*;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

/**
 * Confere os rumores em aberto contra as matérias do feed. Quando uma matéria publicada depois do
 * post fala do mesmo assunto (mesmas marcas e, de preferência, o mesmo modelo ou versão), o rumor
 * vira furo, com a matéria que o confirmou e quanto tempo antes o post saiu.
 */
@Component
public class ScoopMatcher {
  private static final Logger LOG = LoggerFactory.getLogger(ScoopMatcher.class);

  /** Matéria publicada menos que isso depois do post é cobertura simultânea, não confirmação. */
  static final Duration MIN_LEAD = Duration.ofMinutes(10);

  public record Stats(int open, int articles, int scoops, int expired) {}

  record Match(Article article, int sharedAnchors, int sharedKeys) {}

  private final RumorRepository rumors;
  private final RumorArticles feed;
  private final ContentRepository articles;
  private final PostgresStore store;
  private final Duration window;

  public ScoopMatcher(
      RumorRepository rumors,
      RumorArticles feed,
      ContentRepository articles,
      PostgresStore store,
      @Value("${radar.rumors.window-days:60}") int windowDays) {
    this.rumors = rumors;
    this.feed = feed;
    this.articles = articles;
    this.store = store;
    this.window = Duration.ofDays(Math.max(1, Math.min(windowDays, 365)));
  }

  public Stats run() {
    Instant now = Instant.now();
    int expired = 0;
    for (var doc : rumors.stale(now.minus(window), 500)) {
      rumors.merge(doc.getId(), map("status", RumorRepository.EXPIRED, "checkedAt", time(now)));
      expired++;
    }
    var open = rumors.open(now.minus(window), 2000);
    if (open.isEmpty()) return new Stats(0, 0, 0, expired);
    Instant oldest = open.getFirst().getInstant("postedAt");
    // As 5000 matérias mais novas desde o rumor mais antigo; as anteriores já foram comparadas
    // nas rodadas passadas.
    var recent =
        articles
            .base(true)
            .whereGreaterThan("publishedAt", time(oldest.plus(MIN_LEAD)))
            .orderBy("publishedAt", Query.Direction.DESCENDING)
            .limit(5000);
    var candidates = new ArrayList<Candidate>();
    for (var doc : store.query(recent)) {
      var article = articles.decode(doc);
      if (RumorArticles.fromRumor(article)) continue; // rumor não confirma rumor
      if (repeatsRumor(article)) continue;
      candidates.add(
          new Candidate(
              article,
              RumorFilter.tokens(article.title() + " " + String.join(" ", article.summary()))));
    }
    candidates.sort(Comparator.comparing(c -> c.article().publishedAt()));
    int scoops = 0;
    for (var doc : open) {
      var match = best(doc, candidates);
      if (match.isEmpty()) continue;
      confirm(doc.getId(), doc.getInstant("postedAt"), match.get().article());
      scoops++;
    }
    LOG.info(
        "Furos: {} rumores em aberto, {} matérias comparadas, {} confirmados, {} expirados",
        open.size(),
        candidates.size(),
        scoops,
        expired);
    return new Stats(open.size(), candidates.size(), scoops, expired);
  }

  /** Matéria dos veículos lidos pelo Bluesky que ainda fala em vazamento ou fontes. */
  static boolean repeatsRumor(Article article) {
    return TechFeeds.fromBlueskyOutlet(article.sources().getFirst().url())
        && RumorFilter.unconfirmed(article.title() + " " + String.join(" ", article.summary()));
  }

  record Candidate(Article article, Set<String> tokens) {}

  @SuppressWarnings("unchecked")
  static Optional<Match> best(DocumentSnapshot rumor, List<Candidate> candidates) {
    Instant posted = rumor.getInstant("postedAt");
    List<String> keys =
        rumor.get("keys") instanceof List<?> l ? (List<String>) l : List.<String>of();
    List<String> anchors =
        rumor.get("anchors") instanceof List<?> l ? (List<String>) l : List.<String>of();
    return best(posted, keys, anchors, candidates);
  }

  /**
   * A primeira matéria que confirma o rumor ({@code candidates} vem da mais antiga à mais nova).
   */
  static Optional<Match> best(
      Instant posted, List<String> keys, List<String> anchors, List<Candidate> candidates) {
    for (var c : candidates) {
      if (!c.article().publishedAt().isAfter(posted.plus(MIN_LEAD))) continue;
      int sharedAnchors = 0, sharedModels = 0, sharedKeys = 0;
      for (String a : anchors) {
        if (!c.tokens().contains(a)) continue;
        sharedAnchors++;
        if (a.matches(".*\\d.*")) sharedModels++;
      }
      for (String k : keys) if (c.tokens().contains(k)) sharedKeys++;
      if (confirms(sharedAnchors, sharedModels, sharedKeys))
        return Optional.of(new Match(c.article(), sharedAnchors, sharedKeys));
    }
    return Optional.empty();
  }

  /**
   * Mesmo modelo/versão (iphone18, s26, gpt6) e mais uma marca; ou muitas marcas e palavras em
   * comum. Só a marca ("Apple", "iPhone") casa com qualquer matéria e não basta.
   */
  static boolean confirms(int sharedAnchors, int sharedModels, int sharedKeys) {
    if (sharedModels >= 1 && sharedAnchors >= 2) return true;
    if (sharedAnchors >= 4) return true;
    return sharedAnchors >= 3 && sharedKeys >= 6;
  }

  /** Marca o rumor como furo, pela matéria dada. Usado também pela confirmação manual do admin. */
  public void confirm(String rumorId, Instant postedAt, Article article) {
    var source = article.sources().getFirst();
    var confirmation = new LinkedHashMap<String, Object>();
    confirmation.put("articleId", article.id());
    confirmation.put("title", article.title());
    confirmation.put("outlet", source.name());
    confirmation.put("url", source.url());
    confirmation.put("publishedAt", time(article.publishedAt()));
    long lead = Math.max(0, Duration.between(postedAt, article.publishedAt()).toMinutes());
    rumors.merge(
        rumorId,
        map(
            "status",
            RumorRepository.SCOOP,
            "confirmation",
            confirmation,
            "leadMinutes",
            lead,
            "confirmedAt",
            time(Instant.now())));
    feed.markScoop(rumorId, lead);
  }

  public void confirmManually(String rumorId, String articleId) {
    var rumor = rumors.raw(rumorId);
    var article = articles.find(articleId);
    Instant posted = rumor.getInstant("postedAt");
    if (!article.publishedAt().isAfter(posted))
      throw ApiException.invalid("A matéria precisa ter saído depois do post.");
    confirm(rumorId, posted, article);
  }
}
