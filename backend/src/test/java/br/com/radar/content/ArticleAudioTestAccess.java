package br.com.radar.content;

import java.util.concurrent.Executor;
import org.springframework.jdbc.core.JdbcTemplate;

/** Dá aos testes de integração (outro pacote) um ArticleAudio com executor síncrono. */
public final class ArticleAudioTestAccess {
  private ArticleAudioTestAccess() {}

  public static ArticleAudio create(
      JdbcTemplate jdbc, GeminiClient writer, GeminiSpeech speech, Executor executor) {
    return new ArticleAudio(jdbc, writer, speech, executor, 1);
  }
}
