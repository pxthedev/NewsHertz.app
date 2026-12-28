package br.com.radar.community;

import br.com.radar.common.ApiException;
import br.com.radar.content.ContentModels.Page;
import br.com.radar.user.Handles;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;
import org.springframework.transaction.annotation.Transactional;

/**
 * Dados da Comunidade. Toda leitura passa pela mesma regra de visibilidade: ficam de fora as
 * publicações ocultas pela moderação, as que a pessoa denunciou e as de quem ela bloqueou ou de
 * quem a bloqueou (inclusive respostas a uma publicação que ela não pode ver).
 */
@Repository
public class CommunityRepository {
  static final int PAGE_SIZE = 20;

  /** Denúncias distintas que ocultam a publicação até a moderação revisar. */
  static final int AUTO_HIDE_REPORTS = 3;

  /** Publicações e respostas por minuto, por pessoa. */
  static final int PER_MINUTE = 6;

  /** Fotos por dia, por pessoa: elas ocupam espaço no banco. */
  static final int PHOTOS_PER_DAY = 40;

  static final int MAX_FOLLOWS = 2000;

  /** Com uma letra só, a pesquisa traria quase todo mundo. */
  static final int MIN_SEARCH = 2;

  private static final String VIEWER =
      """
      with viewer as (select cast(? as text) as id),
      muted as (
        select b.blocked_id as author from fionova.user_blocks b, viewer v where b.blocker_id = v.id
        union
        select b.blocker_id from fionova.user_blocks b, viewer v where b.blocked_id = v.id)
      """;

  /** Mesma regra de {@link br.com.radar.user.Plans#verified}. */
  private static final String VERIFIED =
      """
      (coalesce((u.data->>'verified')::boolean, false)
        or coalesce(u.data->>'role', '') = 'ADMIN'
        or (coalesce(u.data->>'plan', '') = 'pro' and (u.data->>'planExpiresAt' is null
          or (u.data->>'planExpiresAt')::timestamptz > now())))
      """;

  private static String visible(String post) {
    return """
        (%1$s.hidden_at is null
          and not exists (select 1 from muted m where m.author = %1$s.author_id)
          and not exists (select 1 from fionova.community_reports x, viewer v
            where x.post_id = %1$s.id and x.reporter_id = v.id))
        """
        .formatted(post);
  }

  private static final String POSTS =
      VIEWER
          + """
          select p.id, p.parent_id, p.author_id, p.body, p.created_at,
            coalesce((select string_agg(concat_ws(':', i.id, i.width, i.height), ',' order by i.position)
              from fionova.community_images i where i.post_id = p.id), '') as images,
            a.id as article_id, a.title as article_title, a.category as article_category,
            a.payload->>'imageUrl' as article_image,
            a.payload->>'imageFallbackUrl' as article_image_fallback,
            a.payload->'sources'->0->>'name' as article_publisher,
            a.payload->>'publishedAt' as article_published,
            coalesce(u.data->>'name', 'Leitor') as author, u.handle,
            u.data->>'accentColor' as accent,
            p.author_id = (select id from viewer) as mine,
          """
          + VERIFIED
          + """
             as verified,
            (select count(*) from fionova.community_likes l where l.post_id = p.id) as likes,
            exists (select 1 from fionova.community_likes l, viewer v
              where l.post_id = p.id and l.user_id = v.id) as liked,
            (select count(*) from fionova.community_posts r where r.parent_id = p.id and
          """
          + visible("r")
          + """
            ) as replies
          from fionova.community_posts p
          join fionova.users u on u.owner_id = '' and u.id = p.author_id
          left join lateral (
            select n.id, n.data->>'title' as title, n.data->>'category' as category,
              (n.data->>'payload')::jsonb as payload
            from fionova.articles n
            where n.owner_id = '' and n.id = p.article_id and n.data->>'confirmed' = 'true'
          ) a on true
          where
          """
          + visible("p")
          + """
            and (p.parent_id is null or exists (
              select 1 from fionova.community_posts o where o.id = p.parent_id and
          """
          + visible("o")
          + "))";

  public record Post(
      String id,
      String parentId,
      String authorId,
      String author,
      String authorHandle,
      boolean authorVerified,
      String authorAccent,
      String body,
      Instant createdAt,
      boolean mine,
      int likeCount,
      boolean liked,
      int replyCount,
      List<Image> images,
      ArticleCard article) {}

  /** Matéria em debate; ausente quando não há ou quando ela saiu do ar. */
  public record ArticleCard(
      String id,
      String title,
      String category,
      String publisher,
      String imageUrl,
      String imageFallbackUrl,
      String publishedAt) {}

  /** Publicações sobre uma matéria e quantas são no total. */
  public record Debate(List<Post> items, String nextCursor, int total) {}

  /** Foto de uma publicação; {@code url} é o caminho no próprio servidor. */
  public record Image(String url, int width, int height) {}

  public record Profile(
      String id,
      String name,
      String handle,
      String bio,
      String avatarBase64,
      String accentColor,
      boolean verified,
      Long founderNumber,
      boolean mine,
      int posts,
      int followers,
      int following,
      boolean followedByMe) {}

  /** Pessoa no resultado da pesquisa: sem foto nem bio, que são pesadas para uma lista. */
  public record Person(
      String id,
      String name,
      String handle,
      String accentColor,
      boolean verified,
      boolean mine,
      int followers,
      boolean followedByMe) {}

  public record Reaction(int likeCount, boolean liked) {}

  public record Follow(int followers, boolean followedByMe) {}

  public record Report(
      String postId,
      String authorId,
      String author,
      String body,
      Instant createdAt,
      boolean hidden,
      int reportCount,
      List<String> reasons,
      List<Image> images) {}

  private final JdbcTemplate jdbc;
  private final CommunityNotifications notifications;

  public CommunityRepository(JdbcTemplate jdbc, CommunityNotifications notifications) {
    this.jdbc = jdbc;
    this.notifications = notifications;
  }

  /** Publicações das mais novas para as mais antigas, de todos ou só de quem a pessoa segue. */
  public Page<Post> feed(String viewer, boolean following, Long before) {
    return page(
        viewer,
        "and p.parent_id is null and p.id < ?"
            + (following
                ? " and (p.author_id = (select id from viewer) or p.author_id in ("
                    + "select f.followed_id from fionova.community_follows f, viewer v"
                    + " where f.follower_id = v.id))"
                : "")
            + " order by p.id desc",
        before == null ? Long.MAX_VALUE : before);
  }

  public Page<Post> byAuthor(String viewer, String author, Long before) {
    return page(
        viewer,
        "and p.parent_id is null and p.id < ? and p.author_id = ? order by p.id desc",
        before == null ? Long.MAX_VALUE : before,
        author);
  }

  /** O que estão falando de uma matéria, das publicações mais novas para as mais antigas. */
  public Debate byArticle(String viewer, String article, Long before) {
    var page =
        page(
            viewer,
            "and p.parent_id is null and p.id < ? and p.article_id = ? order by p.id desc",
            before == null ? Long.MAX_VALUE : before,
            article);
    int total =
        count(
            VIEWER
                + "select count(*) from fionova.community_posts p"
                + " join fionova.users u on u.owner_id = '' and u.id = p.author_id"
                + " where p.parent_id is null and p.article_id = ? and "
                + visible("p"),
            viewer,
            article);
    return new Debate(page.items(), page.nextCursor(), total);
  }

  /** Respostas na ordem da conversa (mais antigas primeiro). */
  public Page<Post> replies(String viewer, long post, Long after) {
    find(viewer, post);
    return page(
        viewer, "and p.parent_id = ? and p.id > ? order by p.id", post, after == null ? 0L : after);
  }

  public Post find(String viewer, long id) {
    var found = query(viewer, "and p.id = ?", 1, id);
    if (found.isEmpty()) throw ApiException.missing();
    return found.getFirst();
  }

  @Transactional
  public Post create(
      String author, String body, Long parent, String article, List<CommunityPhoto> photos) {
    // Uma pessoa publica uma coisa de cada vez: o limite vale também para pedidos simultâneos.
    jdbc.query("select pg_advisory_xact_lock(hashtext(?))", rs -> {}, "community:" + author);
    int recent =
        count(
            "select count(*) from fionova.community_posts"
                + " where author_id = ? and created_at > now() - interval '1 minute'",
            author);
    if (recent >= PER_MINUTE)
      throw new ApiException(
          HttpStatus.TOO_MANY_REQUESTS,
          "rate_limited",
          "Calma! Espere um minutinho antes de publicar de novo.");
    if (!photos.isEmpty()
        && photos.size()
                + count(
                    "select count(*) from fionova.community_images i"
                        + " join fionova.community_posts p on p.id = i.post_id"
                        + " where p.author_id = ? and p.created_at > now() - interval '1 day'",
                    author)
            > PHOTOS_PER_DAY)
      throw new ApiException(
          HttpStatus.TOO_MANY_REQUESTS,
          "rate_limited",
          "Você já publicou muitas fotos hoje. Tente de novo amanhã.");
    if (parent != null && find(author, parent).parentId() != null)
      throw ApiException.invalid("Responda à publicação principal.");
    Long id =
        jdbc.queryForObject(
            "insert into fionova.community_posts (author_id, body, parent_id, article_id)"
                + " values (?, ?, ?, ?) returning id",
            Long.class,
            author,
            body,
            parent,
            article);
    for (int i = 0; i < photos.size(); i++) {
      var photo = photos.get(i);
      jdbc.update(
          "insert into fionova.community_images (post_id, position, width, height, data)"
              + " values (?, ?, ?, ?, ?)",
          id,
          i,
          photo.width(),
          photo.height(),
          photo.jpeg());
    }
    if (parent != null) notifications.replied(author, id);
    return find(author, id);
  }

  /** Bytes da foto. Com {@code hidden}, também as de publicações ocultas (moderação). */
  public byte[] image(UUID id, boolean hidden) {
    var found =
        jdbc.query(
            "select i.data from fionova.community_images i"
                + " join fionova.community_posts p on p.id = i.post_id"
                + " left join fionova.community_posts o on o.id = p.parent_id"
                + " where i.id = ? and (? or (p.hidden_at is null and o.hidden_at is null))",
            (rs, i) -> rs.getBytes(1),
            id,
            hidden);
    if (found.isEmpty()) throw ApiException.missing();
    return found.getFirst();
  }

  private static List<Image> images(String value, String path) {
    if (value.isEmpty()) return List.of();
    return Arrays.stream(value.split(","))
        .map(image -> image.split(":"))
        .map(
            image ->
                new Image(path + image[0], Integer.parseInt(image[1]), Integer.parseInt(image[2])))
        .toList();
  }

  public void delete(String author, long id) {
    if (jdbc.update(
            "delete from fionova.community_posts where id = ? and author_id = ?", id, author)
        == 0) throw ApiException.missing();
  }

  @Transactional
  public Reaction like(String user, long id, boolean liked) {
    find(user, id);
    if (liked) {
      jdbc.update(
          "insert into fionova.community_likes (post_id, user_id) values (?, ?)"
              + " on conflict do nothing",
          id,
          user);
      notifications.liked(user, id);
    } else
      jdbc.update(
          "delete from fionova.community_likes where post_id = ? and user_id = ?", id, user);
    return new Reaction(
        count("select count(*) from fionova.community_likes where post_id = ?", id), liked);
  }

  /** Denuncia a publicação. Repetir a denúncia não conta de novo. */
  @Transactional
  public void report(String user, long id, String reason) {
    var authors =
        jdbc.queryForList(
            "select author_id from fionova.community_posts where id = ? for update",
            String.class,
            id);
    if (authors.isEmpty()) throw ApiException.missing();
    if (authors.getFirst().equals(user))
      throw ApiException.invalid("Você não pode denunciar a própria publicação.");
    jdbc.update(
        "insert into fionova.community_reports (post_id, reporter_id, reason) values (?, ?, ?)"
            + " on conflict (post_id, reporter_id) do nothing",
        id,
        user,
        reason);
    jdbc.update(
        """
        update fionova.community_posts set hidden_at = now()
        where id = ? and hidden_at is null and (
          select count(*) from fionova.community_reports
          where post_id = ? and resolved_at is null) >= ?
        """,
        id,
        id,
        AUTO_HIDE_REPORTS);
  }

  public Profile profile(String viewer, String id) {
    var found =
        jdbc.query(
            VIEWER
                + """
                select u.id, coalesce(u.data->>'name', 'Leitor') as name, u.handle,
                  u.data->>'bio' as bio,
                  u.data->>'avatarBase64' as avatar, u.data->>'accentColor' as accent,
                  (u.data->>'founderNumber')::bigint as founder,
                  u.id = (select id from viewer) as mine,
                """
                + VERIFIED
                + """
                   as verified,
                  (select count(*) from fionova.community_posts p
                    where p.author_id = u.id and p.parent_id is null and
                """
                + visible("p")
                + """
                  ) as posts,
                  (select count(*) from fionova.community_follows f
                    where f.followed_id = u.id) as followers,
                  (select count(*) from fionova.community_follows f
                    where f.follower_id = u.id) as following,
                  exists (select 1 from fionova.community_follows f, viewer v
                    where f.follower_id = v.id and f.followed_id = u.id) as followed
                from fionova.users u
                where u.owner_id = '' and u.id = ? and u.data->>'email' is not null
                  and not exists (select 1 from muted m where m.author = u.id)
                """,
            (rs, i) ->
                new Profile(
                    rs.getString("id"),
                    rs.getString("name"),
                    rs.getString("handle"),
                    rs.getString("bio"),
                    rs.getString("avatar"),
                    rs.getString("accent"),
                    rs.getBoolean("verified"),
                    rs.getObject("founder", Long.class),
                    rs.getBoolean("mine"),
                    rs.getInt("posts"),
                    rs.getInt("followers"),
                    rs.getInt("following"),
                    rs.getBoolean("followed")),
            viewer,
            id);
    if (found.isEmpty()) throw ApiException.missing();
    return found.getFirst();
  }

  /**
   * Pessoas pelo começo do @ ou de qualquer palavra do nome, sem diferenciar acentos. Com "@" na
   * frente, procura só pelo @. Fica de fora quem a pessoa bloqueou ou quem a bloqueou.
   */
  public List<Person> search(String viewer, String query) {
    String text = Handles.plain(query).strip().replaceAll("\\s+", " ");
    boolean onlyHandle = text.startsWith("@");
    if (onlyHandle) text = text.substring(1).strip();
    if (text.length() < MIN_SEARCH) return List.of();
    String prefix = text.replaceAll("([\\\\%_])", "\\\\$1") + "%";
    return jdbc.query(
        VIEWER
            + """
            , found as (
              select u.id, u.data, u.handle, u.search_name,
                (select count(*) from fionova.community_follows f
                  where f.followed_id = u.id) as followers,
                exists (select 1 from fionova.community_follows f, viewer v
                  where f.follower_id = v.id and f.followed_id = u.id) as followed
              from fionova.users u
              where u.owner_id = '' and u.handle is not null
                and (u.handle like ? or (? and (u.search_name like ? or u.search_name like ?)))
                and not exists (select 1 from muted m where m.author = u.id)
              order by u.handle = ? desc, followed desc, followers desc, u.search_name, u.handle
              limit ?)
            select u.id, coalesce(u.data->>'name', 'Leitor') as name, u.handle,
              u.data->>'accentColor' as accent, u.id = (select id from viewer) as mine,
              u.followers, u.followed,
            """
            + VERIFIED
            + """
               as verified
            from found u
            order by u.handle = ? desc, u.followed desc, u.followers desc, u.search_name, u.handle
            """,
        (rs, i) ->
            new Person(
                rs.getString("id"),
                rs.getString("name"),
                rs.getString("handle"),
                rs.getString("accent"),
                rs.getBoolean("verified"),
                rs.getBoolean("mine"),
                rs.getInt("followers"),
                rs.getBoolean("followed")),
        viewer,
        prefix,
        !onlyHandle,
        prefix,
        "% " + prefix,
        text,
        PAGE_SIZE,
        text);
  }

  @Transactional
  public Follow follow(String user, String target, boolean follow) {
    if (user.equals(target)) throw ApiException.invalid("Você não pode seguir a si mesmo.");
    profile(user, target);
    if (follow) {
      if (count("select count(*) from fionova.community_follows where follower_id = ?", user)
          >= MAX_FOLLOWS)
        throw ApiException.invalid("Você já segue o limite de " + MAX_FOLLOWS + " pessoas.");
      jdbc.update(
          "insert into fionova.community_follows (follower_id, followed_id) values (?, ?)"
              + " on conflict do nothing",
          user,
          target);
      notifications.followed(user, target);
    } else
      jdbc.update(
          "delete from fionova.community_follows where follower_id = ? and followed_id = ?",
          user,
          target);
    return new Follow(
        count("select count(*) from fionova.community_follows where followed_id = ?", target),
        follow);
  }

  /** Bloqueia a pessoa (vale também para os comentários) e desfaz o seguir nos dois sentidos. */
  @Transactional
  public void block(String user, String target) {
    if (user.equals(target)) throw ApiException.invalid("Você não pode bloquear a si mesmo.");
    if (count(
            "select count(*) from fionova.users where owner_id = '' and id = ?"
                + " and data->>'email' is not null",
            target)
        == 0) throw ApiException.missing();
    jdbc.update(
        "insert into fionova.user_blocks (blocker_id, blocked_id) values (?, ?)"
            + " on conflict do nothing",
        user,
        target);
    jdbc.update(
        "delete from fionova.community_follows where (follower_id = ? and followed_id = ?)"
            + " or (follower_id = ? and followed_id = ?)",
        user,
        target,
        target,
        user);
  }

  // ---- Moderação

  /** Denúncias em aberto, agrupadas por publicação, as mais denunciadas primeiro. */
  public List<Report> reports() {
    return jdbc.query(
        """
        select p.id, p.author_id, p.body, p.created_at, p.hidden_at is not null as hidden,
          coalesce((select string_agg(concat_ws(':', i.id, i.width, i.height), ',' order by i.position)
              from fionova.community_images i where i.post_id = p.id), '') as images,
          coalesce(u.data->>'name', 'Leitor') as author, count(r.id) as reports,
          string_agg(distinct r.reason, ',') as reasons
        from fionova.community_reports r
        join fionova.community_posts p on p.id = r.post_id
        left join fionova.users u on u.owner_id = '' and u.id = p.author_id
        where r.resolved_at is null
        group by p.id, u.data->>'name'
        order by count(r.id) desc, max(r.created_at) desc
        limit 200
        """,
        (rs, i) ->
            new Report(
                rs.getString("id"),
                rs.getString("author_id"),
                rs.getString("author"),
                rs.getString("body"),
                rs.getTimestamp("created_at").toInstant(),
                rs.getBoolean("hidden"),
                rs.getInt("reports"),
                List.of(rs.getString("reasons").split(",")),
                images(rs.getString("images"), "/v1/admin/community/images/")));
  }

  public void hide(long id) {
    changed(
        jdbc.update(
            "update fionova.community_posts set hidden_at = coalesce(hidden_at, now())"
                + " where id = ?",
            id));
  }

  /** Volta a exibir a publicação e encerra as denúncias abertas dela. */
  @Transactional
  public void restore(long id) {
    changed(jdbc.update("update fionova.community_posts set hidden_at = null where id = ?", id));
    jdbc.update(
        "update fionova.community_reports set resolved_at = now()"
            + " where post_id = ? and resolved_at is null",
        id);
  }

  public void remove(long id) {
    changed(jdbc.update("delete from fionova.community_posts where id = ?", id));
  }

  private static void changed(int rows) {
    if (rows == 0) throw ApiException.missing();
  }

  private int count(String sql, Object... args) {
    Integer n = jdbc.queryForObject(sql, Integer.class, args);
    return n == null ? 0 : n;
  }

  private Page<Post> page(String viewer, String filter, Object... args) {
    var rows = query(viewer, filter, PAGE_SIZE + 1, args);
    var items = List.copyOf(rows.subList(0, Math.min(rows.size(), PAGE_SIZE)));
    return new Page<>(items, rows.size() > PAGE_SIZE ? items.getLast().id() : null);
  }

  private List<Post> query(String viewer, String filter, int limit, Object... args) {
    var values = new ArrayList<Object>();
    values.add(viewer);
    values.addAll(List.of(args));
    values.add(limit);
    return jdbc.query(
        POSTS + " " + filter + " limit ?",
        (rs, i) ->
            new Post(
                rs.getString("id"),
                rs.getString("parent_id"),
                rs.getString("author_id"),
                rs.getString("author"),
                rs.getString("handle"),
                rs.getBoolean("verified"),
                rs.getString("accent"),
                rs.getString("body"),
                rs.getTimestamp("created_at").toInstant(),
                rs.getBoolean("mine"),
                rs.getInt("likes"),
                rs.getBoolean("liked"),
                rs.getInt("replies"),
                images(rs.getString("images"), "/v1/community/images/"),
                rs.getString("article_id") == null
                    ? null
                    : new ArticleCard(
                        rs.getString("article_id"),
                        rs.getString("article_title"),
                        rs.getString("article_category"),
                        rs.getString("article_publisher"),
                        rs.getString("article_image"),
                        rs.getString("article_image_fallback"),
                        rs.getString("article_published"))),
        values.toArray());
  }
}
