package br.com.radar.admin;

import br.com.radar.auth.AuthService;
import br.com.radar.auth.IdentityRepository;
import br.com.radar.common.ApiException;
import br.com.radar.content.ContentService;
import br.com.radar.waitlist.WaitlistService;
import java.time.Instant;
import java.time.LocalDate;
import java.util.*;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;

/**
 * Dados do painel de administração: métricas do app e a lista de espera de fundadores.
 *
 * <p>Além do papel ADMIN, a conta precisa estar em {@code radar.admin.dashboard-emails} (padrão: as
 * contas principais). Os emails da lista de espera nunca saem por outra rota. Usuários contam só
 * contas com email: o registro provisório que o app cria antes do login fica de fora.
 */
@RestController
@RequestMapping("/v1/admin")
@PreAuthorize("hasRole('ADMIN')")
public class AdminDashboardController {
  public record Count(String name, long count) {}

  public record Users(
      long total,
      long admins,
      long founders,
      long new24h,
      long new7d,
      long active24h,
      long active7d,
      List<Count> platforms) {}

  public record Articles(long total, long new24h, long new7d, List<Count> categories) {}

  public record Comments(long total, long new24h) {}

  public record Waitlist(int limit, long taken, long remaining, long claimed) {}

  public record Metrics(
      Instant generatedAt,
      Users users,
      Articles articles,
      Comments comments,
      Waitlist waitlist,
      long readerEvents24h,
      long pushTokens) {}

  public record Entry(
      long position, String email, Instant joinedAt, boolean claimed, Instant claimedAt) {}

  public record WaitlistPage(int limit, long taken, long claimed, List<Entry> entries) {}

  /** Uma conta com sessão válida agora; cada aparelho logado é uma sessão. */
  public record SignedIn(
      String email,
      String name,
      String platform,
      boolean admin,
      long sessions,
      Instant lastSeenAt,
      Instant signedInAt) {}

  public record SignedInPage(
      Instant generatedAt, long accounts, long sessions, List<SignedIn> entries) {}

  /** Quem tem a sequência mais longa agora. Sem email: aparelho que ainda não fez login. */
  public record Streaker(String email, String name, long days, boolean readToday) {}

  public record Day(String day, long readers, long reads) {}

  /**
   * Sequência diária de leitura (a mesma regra do app: um dia sem ler quebra a sequência; quem leu
   * ontem e ainda não hoje continua com ela, mas "em risco").
   */
  public record Streaks(
      Instant generatedAt,
      String today,
      long active,
      long readToday,
      long atRisk,
      double average,
      long longestActive,
      long record,
      List<Count> buckets,
      List<Day> days,
      List<Streaker> top) {}

  private final JdbcTemplate jdbc;
  private final WaitlistService waitlist;

  private final IdentityRepository identities;
  private final Set<String> allowed;

  public AdminDashboardController(
      JdbcTemplate jdbc,
      WaitlistService waitlist,
      IdentityRepository identities,
      @Value("${radar.admin.dashboard-emails:${radar.bootstrap.owner-emails:}}") String emails) {
    this.jdbc = jdbc;
    this.waitlist = waitlist;
    this.identities = identities;
    var set = new HashSet<String>();
    for (var e : emails.split(",")) if (e.contains("@")) set.add(AuthService.normalize(e.strip()));
    this.allowed = Set.copyOf(set);
  }

  /** Só as contas liberadas para o painel; outro ADMIN recebe 403. */
  private void requireDashboard(Jwt jwt) {
    String email = jwt == null ? null : identities.user(jwt.getSubject()).getString("email");
    if (email == null || !allowed.contains(AuthService.normalize(email)))
      throw new ApiException(
          HttpStatus.FORBIDDEN, "forbidden", "Essa conta não tem acesso ao painel.");
  }

  @GetMapping("/metrics")
  Metrics metrics(@AuthenticationPrincipal Jwt jwt) {
    requireDashboard(jwt);
    var u =
        jdbc.queryForMap(
            """
        select count(*) as total,
          count(*) filter (where data->>'role' = 'ADMIN') as admins,
          count(*) filter (where data->>'founder' = 'true') as founders,
          count(*) filter (where created_at > now() - interval '24 hours') as new24h,
          count(*) filter (where created_at > now() - interval '7 days') as new7d
        from fionova.users
        where owner_id = '' and data->>'email' is not null
          and coalesce(data->>'deleted', 'false') <> 'true'
        """);
    // Sessões nascem no login e a cada renovação (acesso dura 1 h): bom indicador de uso.
    var active =
        jdbc.queryForMap(
            """
        select
          count(distinct s.data->>'userId')
            filter (where s.created_at > now() - interval '24 hours') as d1,
          count(distinct s.data->>'userId') as d7
        from fionova.sessions s
        join fionova.users u on u.owner_id = '' and u.id = s.data->>'userId'
        where s.owner_id = '' and s.created_at > now() - interval '7 days'
          and u.data->>'email' is not null
        """);
    var platforms =
        counts(
            """
        select coalesce(data->>'platform', 'other') as name, count(*) as count
        from fionova.users
        where owner_id = '' and data->>'email' is not null
          and coalesce(data->>'deleted', 'false') <> 'true'
        group by 1 order by 2 desc
        """);
    var a =
        jdbc.queryForMap(
            """
        select count(*) as total,
          count(*) filter (where created_at > now() - interval '24 hours') as new24h,
          count(*) filter (where created_at > now() - interval '7 days') as new7d
        from fionova.articles where owner_id = ''
        """);
    var categories =
        counts(
            """
        select coalesce(data->>'category', 'sem categoria') as name, count(*) as count
        from fionova.articles where owner_id = ''
        group by 1 order by 2 desc limit 12
        """);
    var c =
        jdbc.queryForMap(
            """
        select count(*) as total,
          count(*) filter (where created_at > now() - interval '24 hours') as new24h
        from fionova.article_comments
        """);
    long events =
        number(
            jdbc.queryForObject(
                "select count(*) from fionova.reader_events"
                    + " where created_at > now() - interval '24 hours'",
                Long.class));
    long push = number(jdbc.queryForObject("select count(*) from fionova.push_tokens", Long.class));
    var status = waitlist.status();
    return new Metrics(
        Instant.now(),
        new Users(
            number(u.get("total")),
            number(u.get("admins")),
            number(u.get("founders")),
            number(u.get("new24h")),
            number(u.get("new7d")),
            number(active.get("d1")),
            number(active.get("d7")),
            platforms),
        new Articles(
            number(a.get("total")), number(a.get("new24h")), number(a.get("new7d")), categories),
        new Comments(number(c.get("total")), number(c.get("new24h"))),
        new Waitlist(status.limit(), status.taken(), status.remaining(), claimed()),
        events,
        push);
  }

  /** Lista de espera em ordem de inscrição. A posição define quem tem direito ao selo. */
  @GetMapping("/waitlist")
  WaitlistPage waitlist(
      @RequestParam(required = false) String q, @AuthenticationPrincipal Jwt jwt) {
    requireDashboard(jwt);
    String filter = q == null ? "" : q.strip().toLowerCase(Locale.ROOT);
    var entries =
        jdbc.query(
            """
        select data->>'email' as email, (data->>'position')::bigint as position,
          data->>'joinedAt' as joined_at, data->>'claimedAt' as claimed_at,
          data->>'claimedBy' is not null as claimed
        from fionova.waitlist
        where owner_id = '' and (? = '' or position(? in data->>'email') > 0)
        order by (data->>'position')::bigint
        """,
            (rs, i) ->
                new Entry(
                    rs.getLong("position"),
                    rs.getString("email"),
                    instant(rs.getString("joined_at")),
                    rs.getBoolean("claimed"),
                    instant(rs.getString("claimed_at"))),
            filter,
            filter);
    var status = waitlist.status();
    return new WaitlistPage(status.limit(), status.taken(), claimed(), entries);
  }

  /**
   * Contas logadas agora, lidas do banco a cada chamada (sem cache).
   *
   * <p>Vale a sessão que não foi revogada, não expirou e foi emitida para as credenciais atuais da
   * conta (trocar a senha desloga). Cada renovação gira a sessão, então há uma ativa por aparelho;
   * a hora em que ela nasceu é a última renovação, e startedAt é o login original.
   */
  @GetMapping("/sessions")
  SignedInPage sessions(
      @RequestParam(required = false) String q, @AuthenticationPrincipal Jwt jwt) {
    requireDashboard(jwt);
    String filter = q == null ? "" : q.strip().toLowerCase(Locale.ROOT);
    var entries =
        jdbc.query(
            """
        select u.data->>'email' as email, u.data->>'name' as name,
          coalesce(u.data->>'platform', 'other') as platform,
          coalesce(u.data->>'role', '') = 'ADMIN' as admin,
          count(*) as sessions,
          max(s.created_at) as last_seen,
          min((s.data->>'startedAt')::timestamptz) as signed_in
        from fionova.sessions s
        join fionova.users u on u.owner_id = '' and u.id = s.data->>'userId'
        where s.owner_id = ''
          and coalesce(s.data->>'revoked', 'false') <> 'true'
          and (s.data->>'expiresAt')::timestamptz > now()
          and coalesce((u.data->>'authVersion')::numeric, 0)
            = coalesce((s.data->>'authVersion')::numeric, 0)
          and u.data->>'email' is not null
          and coalesce(u.data->>'deleted', 'false') <> 'true'
          and (? = '' or position(? in lower(u.data->>'email')) > 0)
        group by u.id, u.data
        order by max(s.created_at) desc
        """,
            (rs, i) ->
                new SignedIn(
                    rs.getString("email"),
                    rs.getString("name"),
                    rs.getString("platform"),
                    rs.getBoolean("admin"),
                    rs.getLong("sessions"),
                    rs.getTimestamp("last_seen").toInstant(),
                    rs.getTimestamp("signed_in") == null
                        ? null
                        : rs.getTimestamp("signed_in").toInstant()),
            filter,
            filter);
    long total = entries.stream().mapToLong(SignedIn::sessions).sum();
    return new SignedInPage(Instant.now(), entries.size(), total, entries);
  }

  @GetMapping("/streaks")
  Streaks streaks(@AuthenticationPrincipal Jwt jwt) {
    requireDashboard(jwt);
    LocalDate today = LocalDate.now(ContentService.ZONE);
    String day = today.toString();
    // Ilhas de dias seguidos por pessoa (dia - número da linha é constante dentro de uma ilha).
    String runs =
        """
        with d as (
          select r.owner_id, r.id::date as day, coalesce((r.data->>'count')::bigint, 0) as reads
          from fionova.user_reading_days r
          join fionova.users u on u.owner_id = '' and u.id = r.owner_id
          where r.id ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
            and coalesce(u.data->>'deleted', 'false') <> 'true'
        ), g as (
          select owner_id, day, day - (row_number() over (partition by owner_id order by day))::int as grp
          from d
        ), runs as (
          select owner_id, max(day) as last, count(*) as len from g group by owner_id, grp
        )
        """;
    var current =
        jdbc.query(
            runs
                + """
        select u.data->>'email' as email, u.data->>'name' as name, r.len, r.last = ?::date as today
        from runs r join fionova.users u on u.owner_id = '' and u.id = r.owner_id
        where r.last >= ?::date - 1
        order by r.len desc, r.last desc
        """,
            (rs, i) ->
                new Streaker(
                    rs.getString("email"),
                    rs.getString("name"),
                    rs.getLong("len"),
                    rs.getBoolean("today")),
            day,
            day);
    long record =
        number(jdbc.queryForObject(runs + "select coalesce(max(len), 0) from runs", Long.class));
    long readToday = current.stream().filter(Streaker::readToday).count();
    double average =
        current.isEmpty()
            ? 0
            : Math.round(current.stream().mapToLong(Streaker::days).average().orElse(0) * 10)
                / 10.0;
    var buckets = new LinkedHashMap<String, Long>();
    for (var name : List.of("1 dia", "2–3 dias", "4–6 dias", "7–13 dias", "14–29 dias", "30+ dias"))
      buckets.put(name, 0L);
    for (var s : current) {
      long n = s.days();
      String name =
          n >= 30
              ? "30+ dias"
              : n >= 14
                  ? "14–29 dias"
                  : n >= 7 ? "7–13 dias" : n >= 4 ? "4–6 dias" : n >= 2 ? "2–3 dias" : "1 dia";
      buckets.merge(name, 1L, Long::sum);
    }
    var byDay = new HashMap<String, Day>();
    jdbc.query(
        """
        select id as day, count(*) as readers, sum(coalesce((data->>'count')::bigint, 0)) as reads
        from fionova.user_reading_days
        where id ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' and id >= ?
        group by id
        """,
        rs -> {
          byDay.put(
              rs.getString("day"),
              new Day(rs.getString("day"), rs.getLong("readers"), rs.getLong("reads")));
        },
        today.minusDays(13).toString());
    var days = new ArrayList<Day>();
    for (int i = 13; i >= 0; i--) {
      String d = today.minusDays(i).toString();
      days.add(byDay.getOrDefault(d, new Day(d, 0, 0)));
    }
    return new Streaks(
        Instant.now(),
        day,
        current.size(),
        readToday,
        current.size() - readToday,
        average,
        current.isEmpty() ? 0 : current.get(0).days(),
        record,
        buckets.entrySet().stream().map(e -> new Count(e.getKey(), e.getValue())).toList(),
        days,
        current.stream().limit(10).toList());
  }

  private long claimed() {
    return number(
        jdbc.queryForObject(
            "select count(*) from fionova.waitlist"
                + " where owner_id = '' and data->>'claimedBy' is not null",
            Long.class));
  }

  private List<Count> counts(String sql) {
    return jdbc.query(sql, (rs, i) -> new Count(rs.getString("name"), rs.getLong("count")));
  }

  private static long number(Object value) {
    return value instanceof Number n ? n.longValue() : 0;
  }

  private static Instant instant(String value) {
    if (value == null || value.isBlank()) return null;
    try {
      return Instant.parse(value);
    } catch (java.time.format.DateTimeParseException e) {
      return null;
    }
  }
}
