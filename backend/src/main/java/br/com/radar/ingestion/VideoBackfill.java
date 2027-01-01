package br.com.radar.ingestion;

import br.com.radar.content.ContentModels.Video;
import br.com.radar.content.ContentRepository;
import java.io.IOException;
import java.time.Duration;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/**
 * Procura o vídeo das matérias importadas, tanto as novas quanto as dos últimos dias. Roda logo
 * depois da coleta, que já deixou a página em cache, e visita cada matéria uma vez.
 */
@Component
@ConditionalOnProperty(name = "radar.ingestion.enabled", havingValue = "true")
public class VideoBackfill {
  private static final Logger LOG = LoggerFactory.getLogger(VideoBackfill.class);
  private static final int BATCH = 20;
  private static final Duration MAX_AGE = Duration.ofDays(7);

  private final ContentRepository articles;
  private final RssFetcher fetcher;
  private final YouTubeVideos youtube;

  public VideoBackfill(ContentRepository articles, RssFetcher fetcher, YouTubeVideos youtube) {
    this.articles = articles;
    this.fetcher = fetcher;
    this.youtube = youtube;
  }

  @Scheduled(
      fixedDelayString = "${radar.ingestion.video-backfill-ms:60000}",
      initialDelayString = "${radar.ingestion.video-backfill-initial-ms:90000}")
  public void run() {
    try {
      int found = search();
      if (found > 0) LOG.info("Vídeos de notícias: {} achados", found);
    } catch (Exception e) {
      LOG.warn("Busca de vídeos das notícias falhou: {}", e.toString());
    }
  }

  /** Quantas matérias ganharam vídeo. Para se o YouTube não responder; o resto fica para depois. */
  public int search() {
    int found = 0;
    for (var article : articles.videoBacklog(BATCH, MAX_AGE)) {
      Video video = article.video();
      if (video == null && !article.sources().isEmpty()) {
        var candidate = fetcher.page(article.sources().getFirst().url()).video();
        video = candidate == null ? null : candidate.video();
        if (candidate != null && candidate.needsYouTube()) {
          try {
            video = youtube.confirm(candidate).orElse(null);
          } catch (IOException e) {
            LOG.warn("YouTube indisponível ao confirmar vídeo: {}", e.toString());
            return found;
          }
        }
        if (video != null) found++;
      }
      articles.fillVideo(article.id(), video);
    }
    return found;
  }
}
