package br.com.radar.content;

import br.com.radar.common.ApiException;
import br.com.radar.user.Plans;
import java.time.Clock;
import java.time.LocalDate;
import java.time.ZoneOffset;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

/**
 * Cota diária da áudio-notícia por plano ({@link Plans#audioDailyLimit}). Cada matéria diferente
 * conta uma vez por dia (UTC, como o Bip); pedir de novo a mesma matéria não gasta. Fica no banco
 * para não zerar quando o servidor reinicia.
 *
 * <p>Além dela, há um teto de narrações novas por mês do calendário ({@link
 * Plans#narrationsMonthlyLimit}), que só conta a matéria que ainda não tinha áudio.
 */
@Service
public class AudioQuota {
  public record Usage(
      String plan, int used, int limit, int remaining, String resetsAt, Month month) {}

  /** Narrações novas pedidas neste mês, o teto do plano e quando a conta zera. */
  public record Month(int used, int limit, int remaining, String resetsAt) {}

  private final JdbcTemplate jdbc;
  private final Clock clock;

  @Autowired
  public AudioQuota(JdbcTemplate jdbc) {
    this(jdbc, Clock.systemUTC());
  }

  AudioQuota(JdbcTemplate jdbc, Clock clock) {
    this.jdbc = jdbc;
    this.clock = clock;
  }

  private LocalDate today() {
    return LocalDate.ofInstant(clock.instant(), ZoneOffset.UTC);
  }

  public Usage usage(String user, String plan) {
    LocalDate day = today();
    int limit = Plans.audioDailyLimit(plan);
    int used = used(user, day);
    return new Usage(
        Plans.PRO.equals(plan) ? Plans.PRO : Plans.FREE,
        Math.min(used, limit),
        limit,
        Math.max(0, limit - used),
        startsAt(day.plusDays(1)),
        month(user, plan, day));
  }

  private Month month(String user, String plan, LocalDate day) {
    LocalDate first = day.withDayOfMonth(1);
    int limit = Plans.narrationsMonthlyLimit(plan);
    int used = narrated(user, first);
    return new Month(
        Math.min(used, limit), limit, Math.max(0, limit - used), startsAt(first.plusMonths(1)));
  }

  private static String startsAt(LocalDate day) {
    return day.atStartOfDay(ZoneOffset.UTC).toInstant().toString();
  }

  private int narrated(String user, LocalDate from) {
    Integer count =
        jdbc.queryForObject(
            "select count(*) from fionova.audio_usage where user_id = ? and day >= ? and narrated",
            Integer.class,
            user,
            from);
    return count == null ? 0 : count;
  }

  private int used(String user, LocalDate day) {
    Integer count =
        jdbc.queryForObject(
            "select count(*) from fionova.audio_usage where user_id = ? and day = ?",
            Integer.class,
            user,
            day);
    return count == null ? 0 : count;
  }

  /**
   * Conta a matéria na cota de hoje, se ainda não contou. Recusa (429) quando a pessoa já usou o
   * limite do plano com outras matérias. Com {@code narration} (a matéria ainda não tem áudio),
   * conta também no teto do mês.
   */
  public void charge(String user, String plan, String articleId, boolean narration) {
    LocalDate day = today();
    LocalDate first = day.withDayOfMonth(1);
    int limit = Plans.audioDailyLimit(plan);
    int monthly = Plans.narrationsMonthlyLimit(plan);
    // Uma instrução só: entra se ainda cabe na cota; a mesma matéria não duplica.
    jdbc.update(
        """
        insert into fionova.audio_usage (user_id, day, article_id, narrated)
        select ?, ?, ?, ?
        where (select count(*) from fionova.audio_usage where user_id = ? and day = ?) < ?
          and (not ? or (select count(*) from fionova.audio_usage
                         where user_id = ? and day >= ? and narrated) < ?)
        on conflict do nothing
        """,
        user,
        day,
        articleId,
        narration,
        user,
        day,
        limit,
        narration,
        user,
        first,
        monthly);
    Integer counted =
        jdbc.queryForObject(
            "select count(*) from fionova.audio_usage"
                + " where user_id = ? and day = ? and article_id = ?",
            Integer.class,
            user,
            day,
            articleId);
    if (counted != null && counted > 0) return;
    boolean pro = Plans.PRO.equals(plan);
    // Ainda cabia no dia: o que acabou foi o teto do mês.
    if (used(user, day) < limit) {
      throw new ApiException(
          HttpStatus.TOO_MANY_REQUESTS,
          pro ? "rate_limited" : "plan_limit",
          "Você já pediu "
              + monthly
              + " narrações novas este mês, e a conta zera no dia 1º. As matérias que já têm áudio"
              + " continuam liberadas."
              + (pro
                  ? ""
                  : " No Pro são " + Plans.NARRATIONS_MONTHLY_PRO + " narrações novas por mês."));
    }
    throw new ApiException(
        HttpStatus.TOO_MANY_REQUESTS,
        pro ? "rate_limited" : "plan_limit",
        pro
            ? "Você já ouviu " + limit + " áudio-notícias hoje. Volte amanhã!"
            : "Você usou as "
                + limit
                + " áudio-notícias grátis de hoje. Volte amanhã ou assine o Pro para ter "
                + Plans.AUDIO_DAILY_PRO
                + " por dia.");
  }

  /** Apaga o que não conta mais: do mês atual, dias passados só importam nas narrações novas. */
  @Scheduled(cron = "0 17 3 * * *", zone = "UTC")
  void cleanUp() {
    LocalDate day = today();
    jdbc.update(
        "delete from fionova.audio_usage where day < ? and (not narrated or day < ?)",
        day.minusDays(2),
        day.withDayOfMonth(1));
  }
}
