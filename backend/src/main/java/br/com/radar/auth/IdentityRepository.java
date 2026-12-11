package br.com.radar.auth;

import static br.com.radar.common.PostgresStore.*;

import br.com.radar.common.*;
import br.com.radar.common.PostgresStore.*;
import com.github.benmanes.caffeine.cache.Cache;
import com.github.benmanes.caffeine.cache.Caffeine;
import java.time.*;
import java.util.*;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

@Repository
public class IdentityRepository {
  private final PostgresStore store;
  private final JdbcTemplate jdbc;

  /** Sessão ativa: dono e fim da validade. Chave: id da sessão (sid). */
  private record Active(String user, Instant expiresAt) {}

  /**
   * Sessões confirmadas ativas há pouco. Sem o cache, cada requisição autenticada consulta o banco.
   * Logout, revogação e troca de senha limpam a entrada na hora; com várias réplicas, as outras
   * percebem em até {@code radar.security.session-cache-seconds}.
   */
  private final Cache<String, Active> activeSessions;

  public IdentityRepository(
      PostgresStore store,
      JdbcTemplate jdbc,
      @Value("${radar.security.session-cache-seconds:30}") long cacheSeconds,
      @Value("${radar.security.session-cache-size:200000}") long cacheSize) {
    this.store = store;
    this.jdbc = jdbc;
    this.activeSessions =
        cacheSeconds <= 0
            ? null
            : Caffeine.newBuilder()
                .expireAfterWrite(Duration.ofSeconds(cacheSeconds))
                .maximumSize(cacheSize)
                .build();
  }

  public DocumentReference userRef(String id) {
    return store.doc("users", id);
  }

  public DocumentSnapshot user(String id) {
    var u = store.get(userRef(id));
    if (!u.exists() || Boolean.TRUE.equals(u.getBoolean("deleted")))
      throw ApiException.unauthorized();
    return u;
  }

  public DocumentSnapshot byEmail(String email) {
    var index = store.get(store.doc("emails", hash(email)));
    return index.exists() ? store.get(userRef(index.getString("userId"))) : null;
  }

  public void create(
      String id, String email, String password, String name, String role, String platform) {
    store.transaction(
        tx -> {
          var index = email == null ? null : store.doc("emails", hash(email));
          if (index != null && await(tx.get(index)).exists())
            throw new ApiException(
                org.springframework.http.HttpStatus.CONFLICT,
                "email_in_use",
                "Esse email já possui uma conta.");
          tx.create(
              userRef(id),
              map(
                  "id",
                  id,
                  "email",
                  email,
                  "passwordHash",
                  password,
                  "name",
                  name,
                  "role",
                  role,
                  "platform",
                  platform,
                  "createdAt",
                  Instant.now().toString(),
                  "following",
                  List.of(),
                  "authVersion",
                  0));
          if (index != null) tx.create(index, Map.of("userId", id));
          return null;
        });
  }

  public void upgrade(String id, String email, String password, String name) {
    store.transaction(
        tx -> {
          var u = await(tx.get(userRef(id)));
          var index = store.doc("emails", hash(email));
          var emailDoc = await(tx.get(index));
          if (!u.exists() || u.getString("email") != null)
            throw ApiException.invalid("Essa conta já foi cadastrada.");
          if (emailDoc.exists())
            throw new ApiException(
                org.springframework.http.HttpStatus.CONFLICT,
                "email_in_use",
                "Esse email já possui uma conta.");
          tx.update(userRef(id), map("email", email, "passwordHash", password, "name", name));
          tx.create(index, Map.of("userId", id));
          return null;
        });
  }

  public void session(String id, String user, String hash, Instant expiry) {
    store.transaction(
        tx -> {
          var u = await(tx.get(userRef(user)));
          require(u);
          tx.create(
              store.doc("sessions", id),
              map(
                  "userId",
                  user,
                  "refreshHash",
                  hash,
                  "expiresAt",
                  time(expiry),
                  "revoked",
                  false,
                  "authVersion",
                  version(u),
                  "startedAt",
                  time(Instant.now())));
          tx.create(store.doc("refreshTokens", hash), Map.of("sessionId", id));
          return null;
        });
  }

  public boolean active(String sid, String user) {
    Instant now = Instant.now();
    if (activeSessions != null) {
      var hit = activeSessions.getIfPresent(sid);
      if (hit != null) return hit.user().equals(user) && hit.expiresAt().isAfter(now);
    }
    // Uma consulta só (sessão + versão de credenciais do dono), pelas chaves primárias.
    var rows =
        jdbc.query(
            """
            select s.data->>'expiresAt'
            from fionova.sessions s
            join fionova.users u on u.owner_id = '' and u.id = s.data->>'userId'
            where s.owner_id = '' and s.id = ? and s.data->>'userId' = ?
              and coalesce(s.data->>'revoked', 'false') <> 'true'
              and coalesce((u.data->>'authVersion')::numeric, 0)
                = coalesce((s.data->>'authVersion')::numeric, 0)
            """,
            (rs, i) -> rs.getString(1),
            sid,
            user);
    if (rows.isEmpty() || rows.getFirst() == null) return false;
    Instant expiresAt = Instant.parse(rows.getFirst());
    if (!expiresAt.isAfter(now)) return false;
    if (activeSessions != null) activeSessions.put(sid, new Active(user, expiresAt));
    return true;
  }

  /** Esquece as sessões de uma pessoa no cache (troca de senha, revogação geral). */
  public void forgetUser(String user) {
    if (activeSessions != null)
      activeSessions.asMap().values().removeIf(a -> a.user().equals(user));
  }

  private void forgetSession(String sid) {
    if (activeSessions != null) activeSessions.invalidate(sid);
  }

  public static long version(DocumentSnapshot doc) {
    Long v = doc.getLong("authVersion");
    return v == null ? 0 : v;
  }

  /** Troca o hash da senha por um equivalente (mesma senha), só se ninguém mudou a senha antes. */
  public void rehashPassword(String user, String expected, String hash) {
    store.transaction(
        tx -> {
          var ref = userRef(user);
          var u = await(tx.get(ref));
          if (u.exists() && expected.equals(u.getString("passwordHash")))
            tx.update(ref, map("passwordHash", hash));
          return null;
        });
  }

  public void revoke(String id) {
    forgetSession(id);
    await(store.doc("sessions", id).update("revoked", true));
    forgetSession(id);
  }

  /**
   * Usuário e sessão resultantes de uma troca de refresh token. [legacySuccessor] indica que a
   * troca repetida casou com o sucessor gerado pela versão anterior do servidor.
   */
  public record Refreshed(DocumentSnapshot user, String sessionId, boolean legacySuccessor) {}

  /**
   * Gira a sessão do refresh token. Se o token já foi girado depois de [reuseSince] e o sucessor
   * (mesmo hash) segue ativo, devolve o sucessor: a troca repetida é idempotente.
   *
   * <p>A nova sessão vale [idle] a partir de agora (prazo de inatividade, renovado a cada troca),
   * limitado a [maxLifetime] desde o login ({@code startedAt}, herdado entre as sessões giradas).
   * Sessões criadas antes desse campo começam a contar na primeira troca.
   */
  public Refreshed consumeRefresh(
      String token,
      String nextId,
      String nextHash,
      String legacyNextHash,
      Duration idle,
      Duration maxLifetime,
      Instant reuseSince) {
    var rotated = new String[1];
    var result =
        store.transaction(
            tx -> {
              Instant now = Instant.now();
              var index = await(tx.get(store.doc("refreshTokens", hash(token))));
              if (!index.exists()) throw ApiException.unauthorized();
              var ref = store.doc("sessions", index.getString("sessionId"));
              rotated[0] = ref.getId();
              var session = await(tx.get(ref));
              if (!session.exists()) throw ApiException.unauthorized();
              var user = await(tx.get(userRef(session.getString("userId"))));
              if (!user.exists() || version(user) != version(session))
                throw ApiException.unauthorized();
              if (Boolean.TRUE.equals(session.getBoolean("revoked"))) {
                var rotatedTo = session.getString("rotatedTo");
                var rotatedAt = session.getString("rotatedAt");
                if (rotatedTo == null
                    || rotatedAt == null
                    || Instant.parse(rotatedAt).isBefore(reuseSince))
                  throw ApiException.unauthorized();
                var next = await(tx.get(store.doc("sessions", rotatedTo)));
                String stored = next.exists() ? next.getString("refreshHash") : null;
                boolean legacy = legacyNextHash != null && legacyNextHash.equals(stored);
                if (!next.exists()
                    || Boolean.TRUE.equals(next.getBoolean("revoked"))
                    || !(nextHash.equals(stored) || legacy)
                    || version(next) != version(user)
                    || !instant(next.getInstant("expiresAt")).isAfter(now))
                  throw ApiException.unauthorized();
                return new Refreshed(user, rotatedTo, legacy);
              }
              if (!instant(session.getInstant("expiresAt")).isAfter(now))
                throw ApiException.unauthorized();
              Instant started =
                  session.get("startedAt") == null ? now : session.getInstant("startedAt");
              Instant expiry = now.plus(idle);
              if (maxLifetime != null) {
                Instant limit = started.plus(maxLifetime);
                if (!limit.isAfter(now)) throw ApiException.unauthorized();
                if (limit.isBefore(expiry)) expiry = limit;
              }
              tx.update(
                  ref, map("revoked", true, "rotatedTo", nextId, "rotatedAt", now.toString()));
              tx.create(
                  store.doc("sessions", nextId),
                  map(
                      "userId",
                      user.getId(),
                      "refreshHash",
                      nextHash,
                      "expiresAt",
                      time(expiry),
                      "revoked",
                      false,
                      "authVersion",
                      version(user),
                      "startedAt",
                      time(started)));
              tx.create(store.doc("refreshTokens", nextHash), Map.of("sessionId", nextId));
              return new Refreshed(user, nextId, false);
            });
    // O acesso da sessão girada deixa de valer na hora, como antes do cache.
    forgetSession(rotated[0]);
    return result;
  }

  public void revokeAll(String user) {
    // Um UPDATE só (índice sessions_user) em vez de um por sessão.
    jdbc.update(
        "update fionova.sessions set data = jsonb_set(data, '{revoked}', 'true'), updated_at = now()"
            + " where owner_id = '' and data->>'userId' = ?"
            + " and coalesce(data->>'revoked', 'false') <> 'true'",
        user);
    forgetUser(user);
  }

  public String social(String uid, String email, String name, String anonymous) {
    return store.transaction(
        tx -> {
          var provider = store.doc("socialIdentities", hash(uid));
          var linked = await(tx.get(provider));
          if (linked.exists()) {
            var u = await(tx.get(userRef(linked.getString("userId"))));
            require(u);
            // Vínculos antigos só guardavam o hash: grava o id do provedor para a exclusão da
            // conta conseguir apagar o usuário no Supabase Auth.
            if (linked.getString("uid") == null) tx.set(provider, identity(u.getId(), uid));
            return u.getId();
          }
          var emailRef = store.doc("emails", hash(email));
          var existing = await(tx.get(emailRef));
          if (existing.exists()) {
            // O verificador só aceita email confirmado pelo provedor (Google/Apple), então o
            // dono do email é o mesmo da conta existente: vincula o acesso a ela.
            var u = await(tx.get(userRef(existing.getString("userId"))));
            require(u);
            tx.set(provider, identity(u.getId(), uid));
            return u.getId();
          }
          var anon = anonymous == null ? null : await(tx.get(userRef(anonymous)));
          String id =
              anon != null && anon.exists() && anon.getString("email") == null
                  ? anonymous
                  : UUID.randomUUID().toString();
          var data =
              map(
                  "id",
                  id,
                  "email",
                  email,
                  "passwordHash",
                  null,
                  "name",
                  name,
                  "role",
                  "USER",
                  "platform",
                  "other",
                  "createdAt",
                  Instant.now().toString(),
                  "following",
                  List.of(),
                  "authVersion",
                  0);
          if (id.equals(anonymous)) tx.update(userRef(id), map("email", email, "name", name));
          else tx.create(userRef(id), data);
          tx.create(provider, identity(id, uid));
          tx.create(emailRef, Map.of("userId", id));
          return id;
        });
  }

  /** Vínculo de login social: dono e id do provedor (ex.: {@code supabase:<uuid>}). */
  private static Map<String, Object> identity(String user, String uid) {
    return Map.of("userId", user, "uid", uid);
  }

  public void linkSocial(String user, String uid, String email) {
    store.transaction(
        tx -> {
          var u = await(tx.get(userRef(user)));
          var ref = store.doc("socialIdentities", hash(uid));
          var linked = await(tx.get(ref));
          if (!u.exists() || u.getString("email") == null || !email.equals(u.getString("email")))
            throw ApiException.invalid("Use o mesmo email da sua conta para vincular esse acesso.");
          if (linked.exists() && !user.equals(linked.getString("userId")))
            throw new ApiException(
                org.springframework.http.HttpStatus.CONFLICT,
                "provider_in_use",
                "Esse acesso já está vinculado a outra conta.");
          tx.set(ref, identity(user, uid));
          return null;
        });
  }
}
