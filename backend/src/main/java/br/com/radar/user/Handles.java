package br.com.radar.user;

import br.com.radar.common.ApiException;
import br.com.radar.content.CommentFilter;
import java.text.Normalizer;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.ThreadLocalRandom;
import java.util.regex.Pattern;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/**
 * O @ de cada conta: 3 a 20 letras sem acento, números ou "_", com pelo menos uma letra, único.
 * Quem ainda não tem recebe um tirado do nome (nunca do email) e pode trocar em Editar perfil.
 */
@Component
public class Handles {
  private static final Logger LOG = LoggerFactory.getLogger(Handles.class);
  private static final Pattern VALID = Pattern.compile("(?=.*[a-z])[a-z0-9_]{3,20}");
  private static final Pattern MARKS = Pattern.compile("\\p{M}+");
  private static final String GENERIC = "leitor";

  /** Nomes que passariam por perfil oficial. O dono do app (ADMIN) pode usar. */
  private static final Set<String> RESERVED =
      Set.of(
          "admin",
          "administrador",
          "adm",
          "bip",
          "suporte",
          "support",
          "ajuda",
          "help",
          "oficial",
          "official",
          "equipe",
          "team",
          "moderador",
          "moderacao",
          "moderator",
          "sistema",
          "system",
          "root",
          "comunidade",
          "community",
          "todos",
          "everyone",
          "null",
          "undefined");

  private final JdbcTemplate jdbc;

  public Handles(JdbcTemplate jdbc) {
    this.jdbc = jdbc;
  }

  /** Confere o @ digitado e o devolve como é guardado: minúsculo e sem o "@". */
  static String validated(String raw, boolean admin) {
    String handle = raw.strip().toLowerCase(Locale.ROOT);
    if (handle.startsWith("@")) handle = handle.substring(1);
    if (!VALID.matcher(handle).matches())
      throw ApiException.invalid(
          "Use de 3 a 20 letras sem acento, números ou _ no nome de usuário, com pelo menos uma"
              + " letra.");
    if (!allowed(handle) || (!admin && reserved(handle)))
      throw ApiException.invalid("Esse nome de usuário não pode ser usado. Escolha outro.");
    return handle;
  }

  static ApiException taken() {
    return new ApiException(
        HttpStatus.CONFLICT, "handle_taken", "Esse nome de usuário já está em uso. Escolha outro.");
  }

  private static boolean reserved(String handle) {
    String plain = handle.replace("_", "");
    return RESERVED.contains(plain) || plain.contains("newshertz");
  }

  private static boolean allowed(String handle) {
    return CommentFilter.allows(handle) && CommentFilter.allows(handle.replace("_", ""));
  }

  /** Minúsculas e sem acentos, para gerar o @ e para pesquisar. */
  public static String plain(String text) {
    return MARKS
        .matcher(Normalizer.normalize(text, Normalizer.Form.NFD))
        .replaceAll("")
        .toLowerCase(Locale.ROOT);
  }

  /** Começo do @ a partir do nome: "João da Silva" vira "joaodasilva". */
  static String base(String name) {
    String base = name == null ? "" : plain(name).replaceAll("[^a-z0-9]", "");
    base = base.substring(0, Math.min(base.length(), 15));
    return VALID.matcher(base).matches() && allowed(base) && !reserved(base) ? base : GENERIC;
  }

  /** Dá um @ à conta que ainda não tem e devolve o que ficou valendo (null sem conta). */
  public String ensure(String user, String name) {
    String base = base(name);
    for (int attempt = 0; attempt < 12; attempt++) {
      // "leitor" sozinho pareceria um perfil do app: sempre leva número.
      String handle =
          attempt == 0 && !base.equals(GENERIC)
              ? base
              : base + ThreadLocalRandom.current().nextInt(100, attempt < 6 ? 10_000 : 100_000);
      try {
        jdbc.update(
            """
            update fionova.users
            set data = jsonb_set(data, '{handle}', to_jsonb(cast(? as text))), updated_at = now()
            where owner_id = '' and id = ? and handle is null and data->>'email' is not null
            """,
            handle,
            user);
        // Outro pedido da mesma pessoa pode ter chegado antes: vale o que está gravado.
        return current(user);
      } catch (DuplicateKeyException e) {
        // Já é de outra pessoa: tenta o próximo.
      }
    }
    return current(user);
  }

  private String current(String user) {
    List<String> found =
        jdbc.queryForList(
            "select handle from fionova.users where owner_id = '' and id = ?", String.class, user);
    return found.isEmpty() ? null : found.getFirst();
  }

  private record Account(String id, String name) {}

  /** Contas criadas antes de o @ existir. Roda uma vez, pouco depois do boot, e pode repetir. */
  @Scheduled(initialDelay = 30_000, fixedDelay = Long.MAX_VALUE)
  public void backfill() {
    try {
      var accounts =
          jdbc.query(
              "select id, data->>'name' as name from fionova.users"
                  + " where owner_id = '' and handle is null and data->>'email' is not null"
                  + " order by created_at",
              (rs, i) -> new Account(rs.getString("id"), rs.getString("name")));
      for (var account : accounts) ensure(account.id(), account.name());
      if (!accounts.isEmpty()) LOG.info("Nome de usuário criado para {} contas", accounts.size());
    } catch (Exception e) {
      LOG.warn("Criação dos nomes de usuário falhou: {}", e.toString());
    }
  }
}
