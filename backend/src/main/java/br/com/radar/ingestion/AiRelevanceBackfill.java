package br.com.radar.ingestion;

import br.com.radar.content.ContentModels.Article;
import br.com.radar.content.ContentRepository;
import java.time.Duration;
import java.util.List;
import java.util.Optional;
import java.util.function.Function;
import java.util.function.Supplier;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/**
 * Avalia as matérias de IA e as do g1 que entraram antes do filtro de tema, ou quando a IA não
 * respondeu na coleta. As fora do tema saem do feed sem serem apagadas. Cada matéria é avaliada uma
 * vez.
 */
@Component
@ConditionalOnProperty(name = "radar.ingestion.enabled", havingValue = "true")
public class AiRelevanceBackfill {
  private static final Logger LOG = LoggerFactory.getLogger(AiRelevanceBackfill.class);
  private static final int MAX_BATCHES = 50;
  private static final Duration MAX_AGE = Duration.ofDays(60);

  private final ContentRepository articles;
  private final AiRelevance relevance;

  public AiRelevanceBackfill(ContentRepository articles, AiRelevance relevance) {
    this.articles = articles;
    this.relevance = relevance;
  }

  @Scheduled(
      fixedDelayString = "${radar.ingestion.relevance-backfill-ms:900000}",
      initialDelayString = "${radar.ingestion.relevance-backfill-initial-ms:60000}")
  public void run() {
    try {
      int hidden = review();
      if (hidden > 0) LOG.info("Notícias fora do tema escondidas: {}", hidden);
    } catch (Exception e) {
      LOG.warn("Revisão de tema das notícias falhou: {}", e.toString());
    }
  }

  /** Quantas matérias saíram do feed. Para na primeira falha da IA; o resto fica para depois. */
  public int review() {
    if (!relevance.enabled()) return 0;
    return review(
            () -> articles.relevanceBacklog("ia", AiRelevance.BATCH, MAX_AGE), relevance::judge)
        + review(
            () ->
                articles.relevanceBacklogFrom(
                    AiRelevance.REVIEWED_SOURCES, AiRelevance.BATCH, MAX_AGE),
            relevance::judgeTech);
  }

  private int review(
      Supplier<List<Article>> backlog,
      Function<List<AiRelevance.Item>, Optional<List<AiRelevance.Verdict>>> judge) {
    int hidden = 0;
    for (int batch = 0; batch < MAX_BATCHES; batch++) {
      var pending = backlog.get();
      if (pending.isEmpty()) break;
      var verdicts =
          judge.apply(
              pending.stream()
                  .map(
                      a ->
                          new AiRelevance.Item(
                              a.title(), a.summary().isEmpty() ? "" : a.summary().getFirst()))
                  .toList());
      if (verdicts.isEmpty()) break;
      for (int i = 0; i < pending.size(); i++) {
        var article = pending.get(i);
        switch (verdicts.get().get(i)) {
          case OFF -> {
            articles.hide(article.id());
            hidden++;
          }
          case TECH -> {
            if ("ia".equals(article.category()))
              articles.recategorize(article.id(), TechFeeds.withoutAi(article.title()));
          }
          case AI -> {}
        }
        articles.markRelevanceChecked(article.id());
      }
    }
    return hidden;
  }
}
