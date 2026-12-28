package br.com.radar.content;

import br.com.radar.delivery.PushDevices;
import br.com.radar.user.UserRepository;
import java.time.Clock;
import java.time.Duration;
import java.util.concurrent.Executor;
import org.springframework.jdbc.core.JdbcTemplate;

/** Dá aos testes de integração (outro pacote) um Briefing com executor e relógio próprios. */
public final class BriefingTestAccess {
  private BriefingTestAccess() {}

  public static Briefing create(
      JdbcTemplate jdbc,
      ContentRepository content,
      UserRepository users,
      GeminiClient writer,
      ArticleAudio audio,
      Executor executor,
      Clock clock) {
    return new Briefing(jdbc, content, users, writer, audio, executor, clock);
  }

  public static BriefingMorning morning(
      Briefing briefing, UserRepository users, PushDevices devices, Clock clock) {
    return new BriefingMorning(briefing, users, devices, true, clock);
  }

  public static Duration ahead() {
    return BriefingMorning.AHEAD;
  }
}
