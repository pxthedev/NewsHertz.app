package br.com.radar.user;

import br.com.radar.auth.AuthService;
import br.com.radar.auth.IdentityRepository;
import br.com.radar.auth.SupabaseAdmin;
import br.com.radar.billing.ProBilling;
import br.com.radar.common.ApiException;
import br.com.radar.common.PostgresStore;
import java.util.List;
import java.util.Objects;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * Exclusão de conta pelo próprio usuário (Perfil > Excluir conta), exigida pela App Store.
 *
 * <p>Apaga tudo o que pertence à pessoa numa transação só: conta, índice de email, sessões e
 * refresh tokens (o token em uso deixa de valer na hora), vínculos sociais, recuperações de senha,
 * eventos de leitura, tokens de push, salvos, leituras, dias de leitura, alertas, entregas
 * pendentes, comentários (com as respostas, curtidas e denúncias deles), curtidas e denúncias que
 * ela fez, bloqueios feitos ou recebidos, publicações e seguidores da Comunidade e a inscrição na
 * lista de espera.
 *
 * <p>Antes de apagar, cancela a assinatura do Pro na Asaas. Se a Asaas não confirmar, a exclusão
 * para com erro: sem a conta, ninguém mais conseguiria cancelar a cobrança pelo app.
 *
 * <p>Depois do commit, se a conta usava login Google/Apple e {@code SUPABASE_SERVICE_ROLE_KEY}
 * estiver configurada, apaga também o usuário no Supabase Auth. Falha ali só é registrada.
 */
@Service
public class AccountDeletion {
  private static final Logger log = LoggerFactory.getLogger(AccountDeletion.class);

  private final JdbcTemplate jdbc;
  private final TransactionTemplate transactions;
  private final IdentityRepository identities;
  private final SupabaseAdmin supabase;
  private final ProBilling billing;

  public AccountDeletion(
      JdbcTemplate jdbc,
      PlatformTransactionManager manager,
      IdentityRepository identities,
      SupabaseAdmin supabase,
      ProBilling billing) {
    this.jdbc = jdbc;
    this.identities = identities;
    this.supabase = supabase;
    this.billing = billing;
    transactions = new TransactionTemplate(manager);
    transactions.setTimeout(60);
  }

  public void delete(String user) {
    billing.cancelIfActive(user);
    List<String> social = transactions.execute(status -> purge(user));
    // Sem a linha em users, a conferência de sessão falha; o cache não pode segurar o acesso.
    identities.forgetUser(user);
    int legacy = 0;
    for (String uid : Objects.requireNonNull(social)) {
      if (uid == null) legacy++;
      else supabase.deleteUser(uid);
    }
    if (legacy > 0)
      log.warn(
          "Conta excluída com {} vínculo(s) social(is) antigo(s) sem id do Supabase:"
              + " remova o usuário manualmente no Supabase Auth, se existir.",
          legacy);
  }

  /** Apaga os dados e devolve os ids de login social (null para vínculos antigos sem o id). */
  private List<String> purge(String user) {
    var found =
        jdbc.queryForList(
            "select data->>'email' from fionova.users where owner_id = '' and id = ? for update",
            String.class,
            user);
    if (found.isEmpty()) throw ApiException.unauthorized();
    String email = found.getFirst();
    String waitlistId = email == null ? null : PostgresStore.hash(AuthService.normalize(email));

    var social =
        jdbc.queryForList(
            "select data->>'uid' from fionova.social_identities"
                + " where owner_id = '' and data->>'userId' = ?",
            String.class,
            user);

    // Credenciais: refresh tokens pelas sessões (chave primária), depois as sessões.
    jdbc.update(
        """
        delete from fionova.refresh_tokens where owner_id = '' and id in (
          select data->>'refreshHash' from fionova.sessions
          where owner_id = '' and data->>'userId' = ?)
        """,
        user);
    for (String table :
        List.of(
            "sessions",
            "emails",
            "social_identities",
            "password_resets",
            "reader_events",
            "push_tokens",
            "widget_devices"))
      jdbc.update(
          "delete from fionova." + table + " where owner_id = '' and data->>'userId' = ?", user);

    // Dados guardados com owner_id = usuário.
    for (String table : List.of("user_saved", "user_reads", "user_reading_days", "user_alerts"))
      jdbc.update("delete from fionova." + table + " where owner_id = ?", user);

    jdbc.update("delete from fionova.user_audio_playlist where user_id = ?", user);
    jdbc.update("delete from fionova.audio_usage where user_id = ?", user);
    jdbc.update("delete from fionova.briefings where user_id = ?", user);

    // Entregas pendentes (push para a pessoa e emails para o endereço dela).
    jdbc.update(
        "delete from fionova.outbox where owner_id = '' and (data->>'userId' = ? or data->>'to' = ?)",
        user,
        email);
    jdbc.update(
        "delete from fionova.waitlist where owner_id = ''"
            + " and (id = ? or data->>'email' = ? or data->>'claimedBy' = ?)",
        waitlistId,
        email,
        user);

    // Comunidade: curtidas, denúncias e bloqueios dela; comentários levam respostas, curtidas e
    // denúncias junto (on delete cascade).
    jdbc.update("delete from fionova.article_comment_likes where user_id = ?", user);
    jdbc.update("delete from fionova.comment_reports where reporter_id = ?", user);
    jdbc.update(
        "delete from fionova.user_blocks where blocker_id = ? or blocked_id = ?", user, user);
    jdbc.update("delete from fionova.article_comments where author_id = ?", user);
    jdbc.update("delete from fionova.community_likes where user_id = ?", user);
    jdbc.update("delete from fionova.community_reports where reporter_id = ?", user);
    jdbc.update(
        "delete from fionova.community_follows where follower_id = ? or followed_id = ?",
        user,
        user);
    jdbc.update(
        "delete from fionova.community_notifications where user_id = ? or actor_id = ?",
        user,
        user);
    jdbc.update("delete from fionova.community_posts where author_id = ?", user);

    jdbc.update("delete from fionova.users where owner_id = '' and id = ?", user);
    return social;
  }
}
