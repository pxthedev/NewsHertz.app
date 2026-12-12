package br.com.radar.waitlist;

import static br.com.radar.common.PostgresStore.*;

import br.com.radar.auth.AuthService;
import br.com.radar.auth.IdentityRepository;
import br.com.radar.common.ApiException;
import br.com.radar.common.PostgresStore;
import br.com.radar.delivery.DeliveryQueue;
import java.time.Instant;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;

/**
 * Lista de espera da Comunidade, limitada às primeiras {@code limit} pessoas.
 *
 * <p>Cada inscrição recebe um número (1 a limit) e um email pelo Resend pedindo que a pessoa crie a
 * conta no app com o mesmo email. Quando a conta existe, ela ganha o selo de fundador.
 */
@Service
public class WaitlistService {
  private static final Logger log = LoggerFactory.getLogger(WaitlistService.class);
  private static final String COUNTER = "waitlist";

  public record Status(int limit, long taken, long remaining) {}

  public record Joined(long position, long remaining, boolean alreadyJoined, boolean founder) {}

  private final PostgresStore store;
  private final IdentityRepository identities;
  private final DeliveryQueue queue;
  private final WaitlistEmail email;
  private final int limit;

  public WaitlistService(
      PostgresStore store,
      IdentityRepository identities,
      DeliveryQueue queue,
      WaitlistEmail email,
      @Value("${radar.waitlist.limit:1000}") int limit) {
    if (limit < 1) throw new IllegalArgumentException("WAITLIST_LIMIT precisa ser maior que zero");
    this.store = store;
    this.identities = identities;
    this.queue = queue;
    this.email = email;
    this.limit = limit;
  }

  public Status status() {
    long taken = Math.min(limit, count(store.get(store.doc("system", COUNTER))));
    return new Status(limit, taken, limit - taken);
  }

  public Joined join(String rawEmail) {
    String address = AuthService.normalize(rawEmail);
    var ref = store.doc("waitlist", hash(address));
    var entry =
        store.transaction(
            tx -> {
              var existing = await(tx.get(ref));
              var counterRef = store.doc("system", COUNTER);
              var counter = await(tx.get(counterRef));
              long taken = count(counter);
              if (existing.exists())
                return new Joined(
                    existing.getLong("position"), Math.max(0, limit - taken), true, false);
              if (taken >= limit)
                throw new ApiException(
                    HttpStatus.CONFLICT,
                    "waitlist_full",
                    "As " + limit + " vagas de fundador já foram preenchidas.");
              long position = taken + 1;
              var now = time(Instant.now());
              tx.create(ref, map("email", address, "position", position, "joinedAt", now));
              tx.set(counterRef, map("count", position, "updatedAt", now));
              var message = email.welcome(position, limit);
              queue.email(
                  tx,
                  "waitlist-" + ref.getId(),
                  address,
                  message.subject(),
                  message.text(),
                  message.html());
              return new Joined(position, limit - position, false, false);
            });
    // Quem já tinha conta com esse email recebe o selo na hora.
    boolean founder = false;
    var user = identities.byEmail(address);
    if (user != null && user.exists()) founder = grantIfWaitlisted(user.getId());
    return new Joined(entry.position(), entry.remaining(), entry.alreadyJoined(), founder);
  }

  /**
   * "Entrar na lista" da Comunidade no app: põe o email da conta na lista de espera. Sessão anônima
   * (sem email) fica só com a marca na conta e entra quando criar a conta ou fizer login. Lista
   * cheia não é erro aqui: a pessoa continua marcada como interessada.
   */
  public void joinFromApp(String userId) {
    var user = identities.user(userId);
    String address = user.getString("email");
    if (address == null || address.isBlank()) return;
    try {
      join(address);
    } catch (ApiException e) {
      if (!"waitlist_full".equals(e.code)) throw e;
    }
  }

  /**
   * Quem tocou em "Entrar na lista" no app antes de estar logado (ou numa versão antiga do
   * servidor, que só marcava a conta) entra na lista no próximo login.
   */
  private void joinIfInterested(String userId) {
    try {
      var user = store.get(identities.userRef(userId));
      if (!user.exists() || user.get("communityJoinedAt") == null) return;
      String address = user.getString("email");
      if (address == null || address.isBlank()) return;
      if (store.get(store.doc("waitlist", hash(AuthService.normalize(address)))).exists()) return;
      join(address);
    } catch (RuntimeException e) {
      log.warn("Não foi possível pôr a conta na lista de espera: {}", e.getClass().getSimpleName());
    }
  }

  /**
   * Dá o selo de fundador se o email da conta estiver na lista. Chamado ao criar conta, entrar com
   * senha, entrar com Google/Apple e vincular um login social.
   *
   * @return true se a conta tem o selo depois da chamada
   */
  public boolean grantIfWaitlisted(String userId) {
    if (userId == null) return false;
    joinIfInterested(userId);
    try {
      return store.transaction(
          tx -> {
            var userRef = identities.userRef(userId);
            var user = await(tx.get(userRef));
            if (!user.exists() || Boolean.TRUE.equals(user.getBoolean("deleted"))) return false;
            if (Boolean.TRUE.equals(user.getBoolean("founder"))) return true;
            String address = user.getString("email");
            if (address == null) return false;
            var entryRef = store.doc("waitlist", hash(AuthService.normalize(address)));
            var entry = await(tx.get(entryRef));
            if (!entry.exists() || entry.getString("claimedBy") != null) return false;
            var now = time(Instant.now());
            tx.update(userRef, map("founder", true, "founderNumber", entry.getLong("position")));
            tx.update(entryRef, map("claimedBy", userId, "claimedAt", now));
            return true;
          });
    } catch (RuntimeException e) {
      // O selo nunca pode impedir o login; tenta de novo no próximo acesso.
      log.warn("Não foi possível conceder o selo de fundador: {}", e.getClass().getSimpleName());
      return false;
    }
  }

  private static long count(DocumentSnapshot counter) {
    if (!counter.exists()) return 0;
    Long value = counter.getLong("count");
    return value == null ? 0 : value;
  }
}
