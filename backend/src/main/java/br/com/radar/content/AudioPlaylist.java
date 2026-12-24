package br.com.radar.content;

import br.com.radar.common.ApiException;
import java.util.List;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

/** Áudio-notícias que a pessoa guardou para ouvir (aba Salvos). */
@Service
public class AudioPlaylist {
  static final int MAX_ITEMS = 200;

  public record Item(String articleId, String addedAt, ArticleAudio.Status audio) {}

  private final JdbcTemplate jdbc;
  private final ArticleAudio audio;

  public AudioPlaylist(JdbcTemplate jdbc, ArticleAudio audio) {
    this.jdbc = jdbc;
    this.audio = audio;
  }

  /** Do mais novo para o mais antigo. Só consulta: não gera áudio nem gasta a cota. */
  public List<Item> items(String user) {
    return jdbc.query(
        """
        select p.article_id, p.added_at, a.status, a.content_hash, a.duration_seconds, a.error,
               a.updated_at < now() - make_interval(mins => ?) as stale
        from fionova.user_audio_playlist p
        join fionova.articles n on n.owner_id = '' and n.id = p.article_id
        left join fionova.article_audio a on a.article_id = p.article_id
        where p.user_id = ?
        order by p.added_at desc, p.article_id
        """,
        (rs, i) ->
            new Item(
                rs.getString("article_id"),
                rs.getTimestamp("added_at").toInstant().toString(),
                audio.describe(
                    rs.getString("article_id"),
                    rs.getString("status"),
                    rs.getString("content_hash"),
                    (Integer) rs.getObject("duration_seconds"),
                    rs.getString("error"),
                    rs.getBoolean("stale"))),
        ArticleAudio.STALE_MINUTES,
        user);
  }

  boolean contains(String user, String articleId) {
    return Boolean.TRUE.equals(
        jdbc.queryForObject(
            "select exists (select 1 from fionova.user_audio_playlist"
                + " where user_id = ? and article_id = ?)",
            Boolean.class,
            user,
            articleId));
  }

  /** Recusa quando a playlist está cheia (antes de gastar a cota ou narrar). */
  void ensureRoom(String user) {
    Integer count =
        jdbc.queryForObject(
            "select count(*) from fionova.user_audio_playlist where user_id = ?",
            Integer.class,
            user);
    if (count != null && count >= MAX_ITEMS)
      throw ApiException.invalid(
          "Sua playlist já tem " + MAX_ITEMS + " áudios. Remova algum para guardar outro.");
  }

  void add(String user, String articleId) {
    jdbc.update(
        "insert into fionova.user_audio_playlist (user_id, article_id) values (?, ?)"
            + " on conflict do nothing",
        user,
        articleId);
  }

  public void remove(String user, String articleId) {
    jdbc.update(
        "delete from fionova.user_audio_playlist where user_id = ? and article_id = ?",
        user,
        articleId);
  }
}
