package br.com.radar.community;

import java.time.Instant;
import java.util.*;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Repository;

/**
 * Avisos da Comunidade (resposta, curtida, novo seguidor). Guarda só quem fez o quê; o texto sai na
 * leitura e respeita bloqueios, moderação, denúncias e o que foi desfeito.
 */
@Repository
public class CommunityNotifications {
  static final String LIKE = "like-", OTHER = "community-";
  private static final int KEEP_DAYS = 30;

  /** Aviso pronto. As curtidas de uma publicação viram um só. */
  public record Notice(
      String id,
      String type,
      String title,
      String subtitle,
      Instant at,
      boolean read,
      String postId,
      String replyId,
      String userId) {
    /** Mesmo formato dos outros alertas de {@code /v1/me/alerts}. */
    public Map<String, Object> alert() {
      var m = new LinkedHashMap<String, Object>();
      m.put("id", id);
      m.put("type", type);
      m.put("title", title);
      m.put("subtitle", subtitle);
      m.put("at", at.toString());
      m.put("read", read);
      m.putAll(target());
      return m;
    }

    /** O que o toque abre: a publicação ou, sem ela, o perfil. */
    public Map<String, String> target() {
      var m = new LinkedHashMap<String, String>();
      if (postId != null) m.put("postId", postId);
      if (replyId != null) m.put("replyId", replyId);
      m.put("userId", userId);
      return m;
    }
  }

  private record Row(
      long id,
      String type,
      String actorId,
      String actor,
      Long post,
      Long parent,
      String body,
      Instant at,
      boolean read) {}

  private static final String VISIBLE =
      """
      select n.id, n.type, n.actor_id, coalesce(u.data->>'name', 'Leitor') as actor,
        n.post_id, p.parent_id, p.body, n.created_at, n.read_at is not null as read
      from fionova.community_notifications n
      join fionova.users u on u.owner_id = '' and u.id = n.actor_id
      left join fionova.community_posts p on p.id = n.post_id
      left join fionova.community_posts o on o.id = p.parent_id
      where n.user_id = ?
        and not exists (select 1 from fionova.user_blocks b
          where (b.blocker_id = n.user_id and b.blocked_id = n.actor_id)
             or (b.blocker_id = n.actor_id and b.blocked_id = n.user_id))
        and p.hidden_at is null and o.hidden_at is null
        and case n.type
          when 'follow' then exists (select 1 from fionova.community_follows f
            where f.follower_id = n.actor_id and f.followed_id = n.user_id)
          when 'like' then exists (select 1 from fionova.community_likes l
            where l.post_id = n.post_id and l.user_id = n.actor_id)
          else not exists (select 1 from fionova.community_reports r
            where r.post_id = n.post_id and r.reporter_id = n.user_id)
        end
      """;

  private final JdbcTemplate jdbc;

  public CommunityNotifications(JdbcTemplate jdbc) {
    this.jdbc = jdbc;
  }

  void replied(String actor, long reply) {
    jdbc.update(
        """
        insert into fionova.community_notifications (user_id, actor_id, type, post_id)
        select o.author_id, r.author_id, 'reply', r.id
        from fionova.community_posts r join fionova.community_posts o on o.id = r.parent_id
        where r.id = ? and r.author_id = ? and o.author_id <> r.author_id
        on conflict do nothing
        """,
        reply,
        actor);
  }

  /** Só a primeira leva de curtidas de uma publicação vai por push; as outras ficam na central. */
  void liked(String actor, long post) {
    jdbc.update(
        """
        insert into fionova.community_notifications (user_id, actor_id, type, post_id, pushed_at)
        select p.author_id, ?, 'like', p.id,
          case when exists (select 1 from fionova.community_notifications n
            where n.type = 'like' and n.post_id = p.id and n.pushed_at is not null) then now() end
        from fionova.community_posts p where p.id = ? and p.author_id <> ?
        on conflict do nothing
        """,
        actor,
        post,
        actor);
  }

  void followed(String actor, String target) {
    jdbc.update(
        "insert into fionova.community_notifications (user_id, actor_id, type)"
            + " values (?, ?, 'follow') on conflict do nothing",
        target,
        actor);
  }

  /** Avisos dos últimos 7 dias, do mais novo para o mais antigo. */
  public List<Notice> recent(String user) {
    return notices(
        rows(
            VISIBLE
                + " and n.created_at > now() - interval '7 days'"
                + " order by n.created_at desc, n.id desc limit 500",
            user));
  }

  /** Marca como lidos os ids que são daqui; os de outros alertas são ignorados. */
  public void read(String user, Collection<String> ids) {
    for (String id : ids) {
      boolean like = id.startsWith(LIKE);
      if (!like && !id.startsWith(OTHER)) continue;
      String number = id.substring((like ? LIKE : OTHER).length());
      if (!number.matches("[0-9]{1,18}")) continue;
      jdbc.update(
          "update fionova.community_notifications set read_at = now()"
              + " where user_id = ? and read_at is null and "
              + (like ? "type = 'like' and post_id = ?" : "id = ?"),
          user,
          Long.parseLong(number));
    }
  }

  /** Quem tem aviso por enviar e algum aparelho para receber. */
  List<String> waiting(int hours) {
    return jdbc.queryForList(
        """
        select distinct n.user_id from fionova.community_notifications n
        where n.pushed_at is null and n.read_at is null
          and n.created_at > now() - make_interval(hours => ?)
          and exists (select 1 from fionova.push_tokens t
            where t.owner_id = '' and t.data->>'userId' = n.user_id)
        """,
        String.class,
        hours);
  }

  /** Assume os avisos por enviar: eles não voltam numa próxima rodada, mesmo se o envio falhar. */
  List<Notice> claim(String user, int hours) {
    var ids =
        jdbc.queryForList(
            "update fionova.community_notifications set pushed_at = now()"
                + " where user_id = ? and pushed_at is null and read_at is null"
                + " and created_at > now() - make_interval(hours => ?) returning id",
            Long.class,
            user,
            hours);
    if (ids.isEmpty()) return List.of();
    var claimed = new HashSet<>(ids);
    return notices(
        rows(VISIBLE + " and n.read_at is null order by n.created_at desc, n.id desc", user)
            .stream()
            .filter(row -> claimed.contains(row.id()))
            .toList());
  }

  @Scheduled(cron = "0 27 3 * * *", zone = "UTC")
  void cleanUp() {
    jdbc.update(
        "delete from fionova.community_notifications"
            + " where created_at < now() - make_interval(days => ?)",
        KEEP_DAYS);
  }

  private List<Row> rows(String sql, String user) {
    return jdbc.query(
        sql,
        (rs, i) ->
            new Row(
                rs.getLong("id"),
                rs.getString("type"),
                rs.getString("actor_id"),
                rs.getString("actor"),
                rs.getObject("post_id", Long.class),
                rs.getObject("parent_id", Long.class),
                rs.getString("body"),
                rs.getTimestamp("created_at").toInstant(),
                rs.getBoolean("read")),
        user);
  }

  private static List<Notice> notices(List<Row> rows) {
    var likes = new HashMap<Long, List<Row>>();
    for (var row : rows)
      if (row.type().equals("like"))
        likes.computeIfAbsent(row.post(), x -> new ArrayList<>()).add(row);
    var out = new ArrayList<Notice>();
    for (var row : rows) {
      // A publicação que se abre é sempre a principal; a resposta vai em replyId.
      String root =
          row.post() == null
              ? null
              : String.valueOf(row.parent() == null ? row.post() : row.parent());
      String reply = row.parent() == null ? null : String.valueOf(row.post());
      switch (row.type()) {
        case "like" -> {
          var all = likes.get(row.post());
          if (all.getFirst() != row) continue; // já entrou com a curtida mais recente
          int others = all.size() - 1;
          out.add(
              new Notice(
                  LIKE + row.post(),
                  "community_like",
                  row.actor()
                      + (others == 0
                          ? " curtiu "
                          : " e mais "
                              + others
                              + (others == 1 ? " pessoa curtiram " : " pessoas curtiram "))
                      + (reply == null ? "sua publicação" : "sua resposta"),
                  excerpt(row.body()),
                  row.at(),
                  all.stream().allMatch(Row::read),
                  root,
                  reply,
                  row.actorId()));
        }
        case "reply" ->
            out.add(
                new Notice(
                    OTHER + row.id(),
                    "community_reply",
                    row.actor() + " respondeu sua publicação",
                    excerpt(row.body()),
                    row.at(),
                    row.read(),
                    root,
                    reply,
                    row.actorId()));
        default ->
            out.add(
                new Notice(
                    OTHER + row.id(),
                    "community_follow",
                    row.actor() + " começou a seguir você",
                    "Veja o perfil na Comunidade.",
                    row.at(),
                    row.read(),
                    null,
                    null,
                    row.actorId()));
      }
    }
    return out;
  }

  static String excerpt(String body) {
    String text = body == null ? "" : body.strip().replaceAll("\\s+", " ");
    if (text.isEmpty()) return "Foto";
    if (text.codePointCount(0, text.length()) <= 140) return text;
    return text.substring(0, text.offsetByCodePoints(0, 139)).strip() + "…";
  }
}
