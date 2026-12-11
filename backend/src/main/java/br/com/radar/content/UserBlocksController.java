package br.com.radar.content;

import java.util.List;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;

/** Pessoas que o leitor bloqueou nos comentários (Perfil > Usuários bloqueados). */
@RestController
@RequestMapping("/v1/me/blocks")
public class UserBlocksController {
  private final JdbcTemplate jdbc;

  public UserBlocksController(JdbcTemplate jdbc) {
    this.jdbc = jdbc;
  }

  public record Blocked(String id, String name) {}

  @GetMapping
  List<Blocked> list(@AuthenticationPrincipal Jwt jwt) {
    return jdbc.query(
        """
        select b.blocked_id, coalesce(u.data->>'name', 'Leitor') as name
        from fionova.user_blocks b
        left join fionova.users u on u.owner_id = '' and u.id = b.blocked_id
        where b.blocker_id = ?
        order by b.created_at desc
        limit 500
        """,
        (rs, i) -> new Blocked(rs.getString("blocked_id"), rs.getString("name")),
        jwt.getSubject());
  }

  /** Desbloqueia. Desbloquear quem não está bloqueado também devolve 204. */
  @DeleteMapping("/{userId}")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void unblock(@PathVariable String userId, @AuthenticationPrincipal Jwt jwt) {
    jdbc.update(
        "delete from fionova.user_blocks where blocker_id = ? and blocked_id = ?",
        jwt.getSubject(),
        userId);
  }
}
