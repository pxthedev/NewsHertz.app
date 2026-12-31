package br.com.radar.ingestion;

import br.com.radar.content.ContentRepository;
import java.time.Duration;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/**
 * Avalia as matérias de IA que entraram antes do filtro de tema, ou quando a IA não respondeu na
 * coleta. As fora do tema saem do feed sem serem apagadas. Cada matéria é avaliada uma vez.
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
      if (hidden > 0) LOG.info("Notícias de IA fora do tema escondidas: {}", hidden);
    } catch (Exception e) {
      LOG.warn("Revisão das notícias de IA falhou: {}", e.toString());
    }
  }

  /** Quantas matérias saíram do feed. Para na primeira falha da IA; o resto fica para depois. */
  public int review() {
    int hidden = 0;
    if (!relevance.enabled()) return hidden;
    for (int batch = 0; batch < MAX_BATCHES; batch++) {
      var pending = articles.relevanceBacklog("ia", AiRelevance.BATCH, MAX_AGE);
      if (pending.isEmpty()) break;
      var verdicts =
          relevance.judge(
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
          case TECH -> articles.recategorize(article.id(), TechFeeds.withoutAi(article.title()));
          case AI -> {}
        }
        articles.markRelevanceChecked(article.id());
      }
    }
    return hidden;
  }
}
