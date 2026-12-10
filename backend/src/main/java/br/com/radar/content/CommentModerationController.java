package br.com.radar.content;

import br.com.radar.common.ApiException;
import jakarta.validation.constraints.Positive;
import java.sql.Array;
import java.sql.SQLException;
import java.time.Instant;
import java.util.Arrays;
import java.util.List;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

/**
 * Fila de moderação dos comentários denunciados. Comentário com {@link
 * ArticleCommentsController#AUTO_HIDE_REPORTS} denúncias já fica oculto até a revisão: aqui o
 * editor oculta, restaura (encerrando as denúncias) ou apaga.
 */
@RestController
@RequestMapping("/v1/admin")
@PreAuthorize("hasRole('ADMIN')")
public class CommentModerationController {
  private final JdbcTemplate jdbc;

  public CommentModerationController(JdbcTemplate jdbc) {
    this.jdbc = jdbc;
  }

  public record Report(
      String commentId,
      String articleId,
      String parentId,
      String body,
      String authorId,
      String author,
      Instant createdAt,
      Instant hiddenAt,
      int reportCount,
      List<String> reasons,
      List<String> details,
      Instant lastReportedAt) {}

  /** Denúncias em aberto, agrupadas por comentário, os mais denunciados primeiro. */
  @GetMapping("/comment-reports")
  List<Report> reports() {
    return jdbc.query(
        """
        select c.id, c.article_id, c.parent_id, c.body, c.author_id, c.created_at, c.hidden_at,
          coalesce(u.data->>'name', 'Leitor') as author,
          count(r.id) as reports,
          array_agg(distinct r.reason) as reasons,
          array_remove(array_agg(r.details order by r.created_at), null) as details,
          max(r.created_at) as last_reported
        from fionova.comment_reports r
        join fionova.article_comments c on c.id = r.comment_id
        left join fionova.users u on u.owner_id = '' and u.id = c.author_id
        where r.resolved_at is null
        group by c.id, u.data
        order by count(r.id) desc, max(r.created_at) desc
        limit 200
        """,
        (rs, i) ->
            new Report(
                rs.getString("id"),
                rs.getString("article_id"),
                rs.getString("parent_id"),
                rs.getString("body"),
                rs.getString("author_id"),
                rs.getString("author"),
                rs.getTimestamp("created_at").toInstant(),
                rs.getTimestamp("hidden_at") == null
                    ? null
                    : rs.getTimestamp("hidden_at").toInstant(),
                rs.getInt("reports"),
                strings(rs.getArray("reasons")),
                strings(rs.getArray("details")),
                rs.getTimestamp("last_reported").toInstant()));
  }

  @PostMapping("/comments/{commentId}/hide")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void hide(@PathVariable @Positive long commentId) {
    if (jdbc.update(
            "update fionova.article_comments set hidden_at = coalesce(hidden_at, now())"
                + " where id = ?",
            commentId)
        == 0) throw ApiException.missing();
  }

  /** Volta a exibir o comentário e encerra as denúncias abertas dele. */
  @PostMapping("/comments/{commentId}/restore")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  @Transactional
  void restore(@PathVariable @Positive long commentId) {
    if (jdbc.update("update fionova.article_comments set hidden_at = null where id = ?", commentId)
        == 0) throw ApiException.missing();
    jdbc.update(
        "update fionova.comment_reports set resolved_at = now()"
            + " where comment_id = ? and resolved_at is null",
        commentId);
  }

  /** Apaga o comentário (com respostas, curtidas e denúncias). */
  @DeleteMapping("/comments/{commentId}")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void delete(@PathVariable @Positive long commentId) {
    if (jdbc.update("delete from fionova.article_comments where id = ?", commentId) == 0)
      throw ApiException.missing();
  }

  private static List<String> strings(Array array) throws SQLException {
    if (array == null) return List.of();
    try {
      return Arrays.stream((Object[]) array.getArray()).map(String::valueOf).toList();
    } finally {
      array.free();
    }
  }
}
