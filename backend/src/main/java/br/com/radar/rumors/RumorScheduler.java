package br.com.radar.rumors;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/** Coleta de rumores no X e no Bluesky e conferência de furos, ligadas por X_RUMORS_ENABLED. */
@Component
@ConditionalOnProperty(name = "radar.rumors.enabled", havingValue = "true")
public class RumorScheduler {
  private static final Logger LOG = LoggerFactory.getLogger(RumorScheduler.class);
  private final RumorCollector collector;
  private final ScoopMatcher matcher;

  public RumorScheduler(RumorCollector collector, ScoopMatcher matcher) {
    this.collector = collector;
    this.matcher = matcher;
  }

  @Scheduled(
      fixedDelayString = "${radar.rumors.delay-ms:1800000}",
      initialDelayString = "${radar.rumors.initial-delay-ms:180000}")
  public void collect() {
    try {
      collector.run();
    } catch (Exception e) {
      LOG.warn("Rumores: rodada falhou: {}", e.getClass().getSimpleName());
    }
  }

  @Scheduled(
      fixedDelayString = "${radar.rumors.match-delay-ms:900000}",
      initialDelayString = "${radar.rumors.match-initial-delay-ms:300000}")
  public void match() {
    try {
      matcher.run();
    } catch (Exception e) {
      LOG.warn("Furos: conferência falhou: {}", e.getClass().getSimpleName());
    }
  }
}
