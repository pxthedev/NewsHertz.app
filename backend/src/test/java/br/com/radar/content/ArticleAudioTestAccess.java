package br.com.radar.content;

import java.util.concurrent.Executor;
import org.springframework.jdbc.core.JdbcTemplate;

/** Dá aos testes de integração (outro pacote) um ArticleAudio com executor síncrono. */
public final class ArticleAudioTestAccess {
  private ArticleAudioTestAccess() {}

  public static ArticleAudio create(
      JdbcTemplate jdbc,
      GeminiClient writer,
      GeminiSpeech speech,
      br.com.radar.ingestion.RssFetcher pages,
      Executor executor) {
    return new ArticleAudio(jdbc, writer, speech, pages, executor, 1);
  }

  /** Cota de áudio com o relógio parado numa data. */
  public static AudioQuota quota(JdbcTemplate jdbc, java.time.Clock clock) {
    return new AudioQuota(jdbc, clock);
  }

  public static void cleanUp(AudioQuota quota) {
    quota.cleanUp();
  }
}
