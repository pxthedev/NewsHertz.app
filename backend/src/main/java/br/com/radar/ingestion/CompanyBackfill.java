package br.com.radar.ingestion;

import br.com.radar.content.Companies;
import br.com.radar.content.ContentRepository;
import java.time.Duration;
import java.time.Instant;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/**
 * Marca as empresas nas matérias importadas antes de o filtro por empresa existir. Roda uma vez,
 * pouco depois do boot, e pode repetir sem efeito: só mexe em quem ainda não tem empresa nenhuma.
 */
@Component
@ConditionalOnProperty(name = "radar.ingestion.enabled", havingValue = "true")
public class CompanyBackfill {
  private static final Logger LOG = LoggerFactory.getLogger(CompanyBackfill.class);
  private static final Duration MAX_AGE = Duration.ofDays(30);
  private static final int LIMIT = 2000;

  private final ContentRepository articles;

  public CompanyBackfill(ContentRepository articles) {
    this.articles = articles;
  }

  @Scheduled(initialDelay = 45_000, fixedDelay = Long.MAX_VALUE)
  public void run() {
    try {
      LOG.info("Empresas marcadas em {} matérias antigas", tag());
    } catch (Exception e) {
      LOG.warn("Marcação de empresas falhou: {}", e.toString());
    }
  }

  int tag() {
    int tagged = 0;
    for (var article : articles.since(Instant.now().minus(MAX_AGE), LIMIT)) {
      if (article.entities().stream().anyMatch(e -> e.type().equals("company"))) continue;
      var found = Companies.of(article.title(), article.summary());
      if (found.isEmpty()) continue;
      articles.addCompanies(article.id(), found);
      tagged++;
    }
    return tagged;
  }
}
