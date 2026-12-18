package br.com.radar.content;

import br.com.radar.auth.IdentityRepository;
import br.com.radar.common.ApiException;
import br.com.radar.content.ContentModels.Page;
import br.com.radar.user.Plans;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import java.time.Instant;
import java.util.List;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/v1/articles/{articleId}/comments")
public class ArticleCommentsController {
  private static final int PAGE_SIZE = 20;
  private final ContentRepository articles;
  private final IdentityRepository identities;
  private final JdbcTemplate jdbc;

  public ArticleCommentsController(
      ContentRepository articles, IdentityRepository identities, JdbcTemplate jdbc) {
    this.articles = articles;
    this.identities = identities;
    this.jdbc = jdbc;
  }

  public record Input(@NotBlank @Size(max = 1000) String body, @Positive Long parentId) {}

  public record Comment(
      String id,
      String author,
      String body,
      Instant createdAt,
      boolean mine,
      int likeCount,
      boolean liked,
      int replyCount,
      boolean authorVerified) {}

  public record Reaction(int likeCount, boolean liked) {}

  @GetMapping
  Page<Comment> list(
      @PathVariable String articleId,
      @RequestParam(required = false) @Positive Long before,
      @RequestParam(required = false) @Positive Long parentId,
      @AuthenticationPrincipal Jwt jwt) {
    requirePublished(articleId);
    // Fora da lista (e da contagem de respostas): comentários ocultos pela moderação, de quem o
    // leitor bloqueou ou de quem bloqueou o leitor, e os que o próprio leitor denunciou.
    var rows =
        jdbc.query(
            """
        with viewer as (select cast(? as text) as id),
        muted as (
          select b.blocked_id as author from fionova.user_blocks b, viewer v
          where b.blocker_id = v.id
          union
          select b.blocker_id from fionova.user_blocks b, viewer v where b.blocked_id = v.id)
        select c.id, c.body, c.created_at, c.author_id, u.data->>'name' as author,
          (coalesce((u.data->>'verified')::boolean, false)
            or coalesce(u.data->>'role', '') = 'ADMIN'
            or (u.data->>'plan' = 'pro' and (u.data->>'planExpiresAt' is null
              or (u.data->>'planExpiresAt')::timestamptz > now()))) as author_verified,
          (select count(*) from fionova.article_comment_likes l where l.comment_id = c.id) as likes,
          exists(select 1 from fionova.article_comment_likes l, viewer v
            where l.comment_id = c.id and l.user_id = v.id) as liked,
          (select count(*) from fionova.article_comments r
            where r.parent_id = c.id and r.hidden_at is null
              and r.author_id not in (select author from muted)
              and not exists (select 1 from fionova.comment_reports x, viewer v
                where x.comment_id = r.id and x.reporter_id = v.id)) as replies
        from fionova.article_comments c
        join fionova.users u on u.owner_id = '' and u.id = c.author_id
        where c.article_id = ? and c.id < ?
          and c.parent_id is not distinct from cast(? as bigint)
          and c.hidden_at is null
          and c.author_id not in (select author from muted)
          and not exists (select 1 from fionova.comment_reports x, viewer v
            where x.comment_id = c.id and x.reporter_id = v.id)
        order by c.id desc limit ?
        """,
            (rs, index) ->
                new Comment(
                    rs.getString("id"),
                    rs.getString("author"),
                    rs.getString("body"),
                    rs.getTimestamp("created_at").toInstant(),
                    rs.getString("author_id").equals(jwt.getSubject()),
                    rs.getInt("likes"),
                    rs.getBoolean("liked"),
                    rs.getInt("replies"),
                    rs.getBoolean("author_verified")),
            jwt.getSubject(),
            articleId,
            before == null ? Long.MAX_VALUE : before,
            parentId,
            PAGE_SIZE + 1);
    List<Comment> page = rows.subList(0, Math.min(rows.size(), PAGE_SIZE));
    return new Page<>(page, rows.size() > PAGE_SIZE ? page.getLast().id() : null);
  }

  @PostMapping
  @ResponseStatus(HttpStatus.CREATED)
  @Transactional
  Comment post(
      @PathVariable String articleId,
      @Valid @RequestBody Input input,
      @AuthenticationPrincipal Jwt jwt) {
    requirePublished(articleId);
    String author = requireAccount(jwt);
    if (input.parentId() != null
        && jdbc.queryForList(
                "select id from fionova.article_comments where id = ? and article_id = ? and parent_id is null for key share",
                Long.class,
                input.parentId(),
                articleId)
            .isEmpty()) throw ApiException.missing();
    String body = input.body().strip();
    if (body.isBlank()
        || body.codePoints()
            .anyMatch(c -> Character.isISOControl(c) && c != '\n' && c != '\r' && c != '\t')) {
      throw ApiException.invalid("Escreva um comentário válido.");
    }
    if (!CommentFilter.allows(body))
      throw new ApiException(
          HttpStatus.UNPROCESSABLE_ENTITY,
          "comment_not_allowed",
          "Seu comentário tem termos que não são permitidos. Edite e tente de novo.");
    return jdbc.queryForObject(
        """
        insert into fionova.article_comments (article_id, author_id, body, parent_id)
        values (?, ?, ?, ?) returning id, created_at
        """,
        (rs, index) ->
            new Comment(
                rs.getString("id"),
                author,
                body,
                rs.getTimestamp("created_at").toInstant(),
                true,
                0,
                false,
                0,
                verified(jwt.getSubject())),
        articleId,
        jwt.getSubject(),
        body,
        input.parentId());
  }

  @PutMapping("/{commentId}/like")
  @Transactional
  Reaction like(
      @PathVariable String articleId,
      @PathVariable @Positive long commentId,
      @AuthenticationPrincipal Jwt jwt) {
    return react(articleId, commentId, jwt, true);
  }

  @DeleteMapping("/{commentId}/like")
  @Transactional
  Reaction unlike(
      @PathVariable String articleId,
      @PathVariable @Positive long commentId,
      @AuthenticationPrincipal Jwt jwt) {
    return react(articleId, commentId, jwt, false);
  }

  private Reaction react(String articleId, long commentId, Jwt jwt, boolean liked) {
    requirePublished(articleId);
    requireAccount(jwt);
    if (jdbc.queryForList(
            "select id from fionova.article_comments where id = ? and article_id = ? for update",
            Long.class,
            commentId,
            articleId)
        .isEmpty()) throw ApiException.missing();
    if (liked) {
      jdbc.update(
          "insert into fionova.article_comment_likes values (?, ?) on conflict do nothing",
          commentId,
          jwt.getSubject());
    } else {
      jdbc.update(
          "delete from fionova.article_comment_likes where comment_id = ? and user_id = ?",
          commentId,
          jwt.getSubject());
    }
    return new Reaction(
        jdbc.queryForObject(
            "select count(*) from fionova.article_comment_likes where comment_id = ?",
            Integer.class,
            commentId),
        liked);
  }

  /** Denúncias distintas que ocultam o comentário até a moderação revisar. */
  static final int AUTO_HIDE_REPORTS = 3;

  public record ReportInput(
      @NotNull @Pattern(regexp = "spam|ofensivo|assedio|outro") String reason,
      @Size(max = 500) String details) {}

  /** Denuncia o comentário. Repetir a denúncia não conta de novo. */
  @PostMapping("/{commentId}/report")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  @Transactional
  void report(
      @PathVariable String articleId,
      @PathVariable @Positive long commentId,
      @Valid @RequestBody ReportInput input,
      @AuthenticationPrincipal Jwt jwt) {
    requirePublished(articleId);
    requireAccount(jwt);
    String author = authorOf(articleId, commentId, true);
    if (author.equals(jwt.getSubject()))
      throw ApiException.invalid("Você não pode denunciar o próprio comentário.");
    String details = input.details() == null ? null : input.details().strip();
    if (details != null
        && details
            .codePoints()
            .anyMatch(c -> Character.isISOControl(c) && c != '\n' && c != '\r' && c != '\t'))
      throw ApiException.invalid("Remova caracteres inválidos da denúncia.");
    jdbc.update(
        """
        insert into fionova.comment_reports (comment_id, reporter_id, reason, details)
        values (?, ?, ?, ?) on conflict (comment_id, reporter_id) do nothing
        """,
        commentId,
        jwt.getSubject(),
        input.reason(),
        details == null || details.isEmpty() ? null : details);
    jdbc.update(
        """
        update fionova.article_comments set hidden_at = now()
        where id = ? and hidden_at is null and (
          select count(distinct reporter_id) from fionova.comment_reports
          where comment_id = ? and resolved_at is null) >= ?
        """,
        commentId,
        commentId,
        AUTO_HIDE_REPORTS);
  }

  /** Bloqueia o autor do comentário: um deixa de ver os comentários do outro. */
  @PostMapping("/{commentId}/block-author")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  @Transactional
  void blockAuthor(
      @PathVariable String articleId,
      @PathVariable @Positive long commentId,
      @AuthenticationPrincipal Jwt jwt) {
    requireAccount(jwt);
    String author = authorOf(articleId, commentId, false);
    if (author.equals(jwt.getSubject()))
      throw ApiException.invalid("Você não pode bloquear a si mesmo.");
    jdbc.update(
        "insert into fionova.user_blocks (blocker_id, blocked_id) values (?, ?)"
            + " on conflict do nothing",
        jwt.getSubject(),
        author);
  }

  private String authorOf(String articleId, long commentId, boolean lock) {
    var authors =
        jdbc.queryForList(
            "select author_id from fionova.article_comments where id = ? and article_id = ?"
                + (lock ? " for update" : ""),
            String.class,
            commentId,
            articleId);
    if (authors.isEmpty()) throw ApiException.missing();
    return authors.getFirst();
  }

  /** Selo: verificado à mão ou assinante Pro (mesma regra do SQL acima, em {@link Plans}). */
  private boolean verified(String user) {
    return Plans.verified(identities.user(user).getData(), Instant.now());
  }

  private String requireAccount(Jwt jwt) {
    var user = identities.user(jwt.getSubject());
    if (user.getString("email") == null)
      throw new ApiException(
          HttpStatus.FORBIDDEN,
          "account_required",
          "Entre com uma conta para interagir com comentários.");
    return user.getString("name");
  }

  @DeleteMapping("/{commentId}")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void delete(
      @PathVariable String articleId,
      @PathVariable @Positive long commentId,
      @AuthenticationPrincipal Jwt jwt) {
    if (jdbc.update(
            "delete from fionova.article_comments where article_id = ? and id = ? and author_id = ?",
            articleId,
            commentId,
            jwt.getSubject())
        == 0) throw ApiException.missing();
  }

  private void requirePublished(String id) {
    if (articles.find(id).publishedAt().isAfter(Instant.now())) throw ApiException.missing();
  }
}
