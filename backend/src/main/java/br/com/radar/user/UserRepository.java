package br.com.radar.user;

import static br.com.radar.common.PostgresStore.*;
import static br.com.radar.user.UserModels.*;

import br.com.radar.auth.IdentityRepository;
import br.com.radar.common.*;
import br.com.radar.common.PostgresStore.*;
import br.com.radar.content.*;
import br.com.radar.delivery.WebPushClient;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.time.*;
import java.util.*;
import javax.imageio.ImageIO;
import javax.imageio.stream.MemoryCacheImageInputStream;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

@Repository
public class UserRepository {
  private final PostgresStore store;
  private final JsonStore json;
  private final IdentityRepository identities;
  private final ContentRepository content;
  private final ContentCache cache;
  private final JdbcTemplate jdbc;
  private final Handles handles;

  public UserRepository(
      PostgresStore store,
      JsonStore json,
      IdentityRepository identities,
      ContentRepository content,
      ContentCache cache,
      JdbcTemplate jdbc,
      Handles handles) {
    this.store = store;
    this.json = json;
    this.identities = identities;
    this.content = content;
    this.cache = cache;
    this.jdbc = jdbc;
    this.handles = handles;
  }

  public CollectionReference collection(String user, String name) {
    return identities.userRef(user).collection(name);
  }

  /** Plano em vigor da pessoa ({@link Plans#FREE} ou {@link Plans#PRO}). */
  public String plan(String user) {
    return Plans.of(identities.user(user).getData(), Instant.now());
  }

  public Map<String, Object> profile(String user) {
    var u = identities.user(user);
    var data = u.getData();
    var now = Instant.now();
    String plan = Plans.of(data, now);
    boolean pro = Plans.PRO.equals(plan);
    String accent = u.getString("accentColor");
    String handle = u.getString("handle");
    if (handle == null && u.getString("email") != null)
      handle = handles.ensure(user, u.getString("name"));
    var result =
        map(
            "id",
            u.getId(),
            "name",
            u.getString("name"),
            "handle",
            handle,
            "bio",
            u.getString("bio"),
            "avatarBase64",
            u.getString("avatarBase64"),
            "createdAt",
            u.getString("createdAt"),
            "email",
            u.getString("email"),
            "anonymous",
            u.getString("email") == null,
            // Campos Pro ficam guardados se o plano acabar, mas só aparecem enquanto ele vale.
            "headline",
            pro ? u.getString("headline") : null,
            "pronouns",
            u.getString("pronouns"),
            "location",
            pro ? u.getString("location") : null,
            "website",
            pro ? u.getString("website") : null,
            "accentColor",
            accent == null || pro || Plans.FREE_ACCENTS.contains(accent) ? accent : null,
            "role",
            u.getString("role"),
            "admin",
            "ADMIN".equals(u.getString("role")),
            "verified",
            Plans.verified(data, now),
            "founder",
            Boolean.TRUE.equals(u.getBoolean("founder")),
            "founderNumber",
            u.getLong("founderNumber"));
    result.put("plan", planInfo(data, plan));
    return result;
  }

  /** Resumo do plano para o app mostrar o que está liberado. */
  static Map<String, Object> planInfo(Map<String, Object> data, String plan) {
    boolean pro = Plans.PRO.equals(plan);
    var info = new LinkedHashMap<String, Object>();
    info.put("id", plan);
    info.put("expiresAt", pro && data != null ? data.get("planExpiresAt") : null);
    // Assinatura ativa na Asaas: o Pro renova sozinho todo mês (DELETE /v1/me/pro cancela).
    info.put("renews", data != null && data.get("asaasSubscriptionId") != null);
    info.put("bipDailyLimit", Plans.bipDailyLimit(plan));
    info.put("audioDailyLimit", Plans.audioDailyLimit(plan));
    info.put("narrationsMonthlyLimit", Plans.narrationsMonthlyLimit(plan));
    info.put("verifiedBadge", pro);
    info.put("videoScripts", pro);
    info.put("profileFields", pro ? List.of("headline", "location", "website") : List.of());
    info.put(
        "accentColors",
        pro
            ? List.of(UserModels.ACCENTS.split("\\|"))
            : List.of(UserModels.ACCENTS.split("\\|")).stream()
                .filter(Plans.FREE_ACCENTS::contains)
                .toList());
    return info;
  }

  /** Dá ou tira o Pro (admin). {@code expiresAt} nulo = sem data de fim. */
  public Map<String, Object> setPlan(String user, String plan, Instant expiresAt) {
    require(store.get(identities.userRef(user)));
    var changes =
        Plans.PRO.equals(plan)
            ? map(
                "plan",
                Plans.PRO,
                "planExpiresAt",
                expiresAt == null ? FieldValue.delete() : expiresAt.toString())
            : map("plan", FieldValue.delete(), "planExpiresAt", FieldValue.delete());
    await(identities.userRef(user).update(changes));
    return profile(user);
  }

  public Map<String, Object> updateProfile(String user, ProfileUpdate profile) {
    var account = identities.user(user);
    if (account.getString("email") == null) throw ApiException.unauthorized();
    String name = profile.name().strip();
    if (name.isEmpty() || name.codePoints().anyMatch(Character::isISOControl)) {
      throw ApiException.invalid("Informe um nome válido.");
    }

    boolean pro = Plans.PRO.equals(plan(user));
    if (!pro) requireFree(profile);

    var changes = map("name", name, "bio", profile.bio().strip());
    if (profile.handle() != null && !profile.handle().isBlank())
      changes.put(
          "handle", Handles.validated(profile.handle(), "ADMIN".equals(account.getString("role"))));
    optionalText(changes, "headline", profile.headline());
    optionalText(changes, "pronouns", profile.pronouns());
    optionalText(changes, "location", profile.location());
    if (profile.website() != null)
      changes.put(
          "website",
          profile.website().isBlank()
              ? FieldValue.delete()
              : validatedWebsite(profile.website().strip()));
    if (profile.accentColor() != null) changes.put("accentColor", profile.accentColor());
    if (profile.avatarBase64() != null) {
      if (profile.removeAvatar())
        throw ApiException.invalid("Escolha uma única alteração de foto.");
      changes.put("avatarBase64", validatedAvatar(profile.avatarBase64()));
    } else if (profile.removeAvatar()) {
      changes.put("avatarBase64", FieldValue.delete());
    }
    try {
      await(identities.userRef(user).update(changes));
    } catch (org.springframework.dao.DuplicateKeyException e) {
      throw Handles.taken(); // o @ é o único campo do perfil que não pode repetir
    }
    return profile(user);
  }

  /**
   * No plano grátis, recusa campos e cores do Pro. Limpar um campo Pro ("") é permitido, para quem
   * saiu do Pro poder apagar o que tinha.
   */
  static void requireFree(ProfileUpdate profile) {
    boolean proField =
        filled(profile.headline()) || filled(profile.location()) || filled(profile.website());
    boolean proAccent =
        profile.accentColor() != null && !Plans.FREE_ACCENTS.contains(profile.accentColor());
    if (proField || proAccent) {
      throw new ApiException(
          org.springframework.http.HttpStatus.FORBIDDEN,
          "pro_required",
          proAccent
              ? "Essa cor de destaque faz parte do NewsHertz Pro."
              : "Título, localização e site no perfil fazem parte do NewsHertz Pro.");
    }
  }

  private static boolean filled(String value) {
    return value != null && !value.isBlank();
  }

  private static void optionalText(Map<String, Object> changes, String field, String value) {
    if (value == null) return;
    String v = value.strip();
    if (v.codePoints().anyMatch(Character::isISOControl))
      throw ApiException.invalid("Remova caracteres inválidos do perfil.");
    changes.put(field, v.isEmpty() ? FieldValue.delete() : v);
  }

  static String validatedWebsite(String raw) {
    String url = raw.contains("://") ? raw : "https://" + raw;
    try {
      var uri = new java.net.URI(url);
      String scheme = uri.getScheme() == null ? "" : uri.getScheme().toLowerCase(Locale.ROOT);
      if (!Set.of("http", "https").contains(scheme)
          || uri.getHost() == null
          || !uri.getHost().contains(".")
          || uri.getUserInfo() != null) throw new java.net.URISyntaxException(url, "host");
      return uri.toString();
    } catch (java.net.URISyntaxException e) {
      throw ApiException.invalid("Informe um site válido (ex.: https://seusite.com).");
    }
  }

  static String validatedAvatar(String image) {
    try {
      byte[] bytes = Base64.getDecoder().decode(image);
      if (bytes.length == 0 || bytes.length > 256 * 1024) throw invalidAvatar();
      try (var input = new MemoryCacheImageInputStream(new ByteArrayInputStream(bytes))) {
        var readers = ImageIO.getImageReaders(input);
        if (!readers.hasNext()) throw invalidAvatar();
        var reader = readers.next();
        try {
          if (!Set.of("jpeg", "png").contains(reader.getFormatName().toLowerCase(Locale.ROOT))) {
            throw invalidAvatar();
          }
          reader.setInput(input, true, true);
          int width = reader.getWidth(0);
          int height = reader.getHeight(0);
          if (width < 1 || height < 1 || width > 1024 || height > 1024 || reader.read(0) == null)
            throw invalidAvatar();
        } finally {
          reader.dispose();
        }
      }
      return Base64.getEncoder().encodeToString(bytes);
    } catch (IllegalArgumentException | IOException e) {
      throw invalidAvatar();
    }
  }

  private static ApiException invalidAvatar() {
    return ApiException.invalid("Escolha uma imagem JPG ou PNG de até 256 KB.");
  }

  public Prefs prefs(String user) {
    var u = identities.user(user);
    String raw = u.getString("prefs");
    if (raw == null) throw ApiException.missing();
    var p = json.read(raw, Prefs.class);
    return new Prefs(
        p.topics(),
        p.alertLevel(),
        p.digestTimes(),
        p.quietHours(),
        p.showRumors(),
        p.urgentAlerts(),
        following(user),
        !Boolean.FALSE.equals(p.communityAlerts()));
  }

  public List<String> topics(String user) {
    try {
      return prefs(user).topics();
    } catch (ApiException e) {
      if (e.status.value() == 404) return List.of();
      throw e;
    }
  }

  @SuppressWarnings("unchecked")
  public List<String> following(String user) {
    Object f = identities.user(user).get("following");
    return f instanceof List<?> ? (List<String>) f : List.of();
  }

  public void savePrefs(String user, Prefs prefs) {
    Prefs p = prefs;
    if (prefs.communityAlerts() == null) {
      String raw = identities.user(user).getString("prefs");
      p =
          new Prefs(
              prefs.topics(),
              prefs.alertLevel(),
              prefs.digestTimes(),
              prefs.quietHours(),
              prefs.showRumors(),
              prefs.urgentAlerts(),
              prefs.followedEntities(),
              raw == null ? null : json.read(raw, Prefs.class).communityAlerts());
    }
    await(
        identities
            .userRef(user)
            .update(
                map(
                    "prefs",
                    json.write(p),
                    "following",
                    p.followedEntities().stream().distinct().toList())));
  }

  public void follow(String user, String entity, boolean enabled) {
    store.transaction(
        tx -> {
          var ref = identities.userRef(user);
          var u = await(tx.get(ref));
          require(u);
          var following = new LinkedHashSet<String>();
          Object f = u.get("following");
          if (f instanceof List<?> list) list.forEach(x -> following.add((String) x));
          if (enabled) following.add(entity);
          else following.remove(entity);
          if (following.size() > 200)
            throw ApiException.invalid("Você já segue o limite de 200 entidades.");
          tx.update(ref, "following", new ArrayList<>(following));
          return null;
        });
  }

  public List<Map<String, Object>> saved(String user) {
    var docs =
        store.query(collection(user, "saved").orderBy("savedAt", Query.Direction.DESCENDING));
    var result = new ArrayList<Map<String, Object>>();
    for (int i = 0; i < docs.size(); i += 100) {
      var chunk = docs.subList(i, Math.min(i + 100, docs.size()));
      var refs =
          chunk.stream()
              .map(d -> store.doc("articles", d.getId()))
              .toArray(DocumentReference[]::new);
      var exists = new HashSet<String>();
      await(store.getAll(refs)).stream()
          .filter(DocumentSnapshot::exists)
          .forEach(d -> exists.add(d.getId()));
      for (var doc : chunk)
        if (exists.contains(doc.getId()))
          result.add(
              map(
                  "articleId",
                  doc.getId(),
                  "savedAt",
                  instant(doc.getInstant("savedAt")).toString(),
                  "progress",
                  doc.getDouble("progress"),
                  "archived",
                  doc.getBoolean("archived")));
    }
    return result;
  }

  public void save(String user, String article, SavedPatch p) {
    store.transaction(
        tx -> {
          var articleDoc = await(tx.get(store.doc("articles", article)));
          require(articleDoc);
          var ref = collection(user, "saved").document(article);
          var existing = await(tx.get(ref));
          var data =
              existing.exists()
                  ? new HashMap<>(existing.getData())
                  : map("savedAt", time(Instant.now()), "progress", 0.0, "archived", false);
          if (p.progress() != null) data.put("progress", p.progress());
          if (p.archived() != null) data.put("archived", p.archived());
          tx.set(ref, data);
          return null;
        });
  }

  public void unsave(String user, String article) {
    await(collection(user, "saved").document(article).delete());
  }

  /**
   * Leitura confirmada pelo leitor (botão "Li esta notícia"). Só ela conta para a sequência de dias
   * e para os furos. Cada matéria conta uma única vez, no dia em que foi confirmada.
   */
  public Map<String, Object> confirmRead(String user, String article) {
    String day = LocalDate.now(ContentService.ZONE).toString();
    boolean alreadyRead = confirmed(user, article);
    boolean[] scoopFlag = {false};
    if (!alreadyRead) alreadyRead = !recordRead(user, article, day, scoopFlag);
    var result = map("articleId", article, "alreadyRead", alreadyRead, "scoop", scoopFlag[0]);
    result.put("stats", weekly(user));
    return result;
  }

  public boolean confirmed(String user, String article) {
    return !store
        .query(collection(user, "reads").whereEqualTo("articleId", article).limit(1))
        .isEmpty();
  }

  private boolean recordRead(String user, String article, String day, boolean[] scoopFlag) {
    return store.transaction(
        tx -> {
          var a = await(tx.get(store.doc("articles", article)));
          require(a);
          var ref = collection(user, "reads").document(day + "_" + article);
          var old = await(tx.get(ref));
          var dayRef = collection(user, "readingDays").document(day);
          var daily = await(tx.get(dayRef));
          if (old.exists()) return false;
          boolean scoop = Boolean.TRUE.equals(a.getBoolean("firstInBrazil"));
          scoopFlag[0] = scoop;
          long lead = a.getLong("leadMinutes") == null ? 0 : a.getLong("leadMinutes");
          tx.create(
              ref, map("articleId", article, "day", day, "scoop", scoop, "leadMinutes", lead));
          var data =
              daily.exists()
                  ? new HashMap<>(daily.getData())
                  : map("day", day, "count", 0L, "scoops", 0L, "leadTotal", 0L);
          data.put("count", ((Number) data.get("count")).longValue() + 1);
          if (scoop) {
            data.put("scoops", ((Number) data.get("scoops")).longValue() + 1);
            data.put("leadTotal", ((Number) data.get("leadTotal")).longValue() + lead);
          }
          tx.set(dayRef, data);
          tx.set(
              store.doc("readerEvents", hash(user + "|" + article + "|" + day)),
              map("userId", user, "articleId", article, "day", day));
          return true;
        });
  }

  public Map<String, Object> weekly(String user) {
    LocalDate today = LocalDate.now(ContentService.ZONE),
        monday = today.minusDays(today.getDayOfWeek().getValue() - 1);
    // Os 90 dias mais recentes já trazem a semana e, quase sempre, a sequência inteira.
    var recent = readingDays(user, today);
    var index = new HashMap<String, DocumentSnapshot>();
    recent.forEach(d -> index.put(d.getId(), d));
    var days = new ArrayList<Long>();
    long scoops = 0, lead = 0;
    for (int i = 0; i < 7; i++) {
      var row = index.get(monday.plusDays(i).toString());
      days.add(row == null ? 0 : row.getLong("count"));
      if (row != null) {
        scoops += row.getLong("scoops");
        lead += row.getLong("leadTotal");
      }
    }
    int streak = 0;
    LocalDate date = today;
    // Uma consulta por bloco de 90 dias, para sequências longas sem ler todo o histórico.
    boolean started = false, done = false;
    while (!done) {
      if (recent.isEmpty()) break;
      for (var row : recent) {
        var actual = LocalDate.parse(row.getId());
        if (!started && actual.equals(today.minusDays(1))) date = actual;
        if (!actual.equals(date)) {
          done = true;
          break;
        }
        started = true;
        streak++;
        date = date.minusDays(1);
      }
      if (done || recent.size() < 90) break;
      recent = readingDays(user, date);
    }
    return Map.of(
        "scoops",
        scoops,
        "avgLeadMinutes",
        scoops == 0 ? 0 : Math.round((double) lead / scoops),
        "streakDays",
        streak,
        "perDay",
        days);
  }

  private List<DocumentSnapshot> readingDays(String user, LocalDate until) {
    return store.query(
        collection(user, "readingDays")
            .whereLessThanOrEqualTo("day", until.toString())
            .orderBy("day", Query.Direction.DESCENDING)
            .limit(90));
  }

  public List<Map<String, Object>> alerts(String user) {
    return store
        .query(
            collection(user, "alerts")
                .whereGreaterThanOrEqualTo("at", time(Instant.now().minus(Duration.ofDays(7))))
                .orderBy("at", Query.Direction.DESCENDING)
                .limit(500))
        .stream()
        .map(
            d -> {
              var m = new LinkedHashMap<>(d.getData());
              m.put("id", d.getId());
              m.put("at", instant(d.getInstant("at")).toString());
              return (Map<String, Object>) m;
            })
        .toList();
  }

  public void readAlerts(String user, List<String> ids) {
    store.transaction(
        tx -> {
          var docs = new ArrayList<DocumentSnapshot>();
          for (String id : ids) docs.add(await(tx.get(collection(user, "alerts").document(id))));
          for (var doc : docs) if (doc.exists()) tx.update(doc.getReference(), "read", true);
          return null;
        });
  }

  public void push(String user, PushToken p) {
    if ("webpush".equals(p.kind())) {
      WebPushClient.Subscription subscription;
      try {
        subscription = json.read(p.token(), WebPushClient.Subscription.class);
      } catch (RuntimeException e) {
        throw ApiException.invalid("Inscrição de notificações inválida.");
      }
      if (subscription == null || !WebPushClient.allowed(subscription.endpoint()))
        throw ApiException.invalid("Inscrição de notificações inválida.");
    }
    await(
        store
            .doc("pushTokens", hash(p.token()))
            .set(
                map(
                    "token",
                    p.token(),
                    "userId",
                    user,
                    "platform",
                    p.platform(),
                    "kind",
                    p.kind() == null ? "token" : p.kind(),
                    "updatedAt",
                    time(Instant.now()))));
  }

  public void waitlist(String user) {
    store.transaction(
        tx -> {
          var ref = identities.userRef(user);
          var u = await(tx.get(ref));
          require(u);
          if (u.get("communityJoinedAt") == null)
            tx.update(ref, "communityJoinedAt", Instant.now().toString());
          return null;
        });
  }

  public String createAlert(AlertRequest a) {
    identities.user(a.userId());
    if (a.articleId() != null) require(store.get(store.doc("articles", a.articleId())));
    String id = UUID.randomUUID().toString();
    await(
        collection(a.userId(), "alerts")
            .document(id)
            .create(
                map(
                    "type",
                    a.type(),
                    "category",
                    a.category(),
                    "title",
                    a.title(),
                    "subtitle",
                    a.subtitle(),
                    "articleId",
                    a.articleId(),
                    "at",
                    time(Instant.now()),
                    "read",
                    false)));
    return id;
  }

  /** Mais lidas da semana: iguais para todos, recalculadas uma vez por janela do cache. */
  public List<Map<String, Object>> trending() {
    return cache.get("trending", this::loadTrending);
  }

  private List<Map<String, Object>> loadTrending() {
    // O banco conta e devolve só o topo, em vez de trazer todas as leituras da semana.
    var readers = new LinkedHashMap<String, Integer>();
    jdbc.query(
        """
        select data->>'articleId' as article, count(distinct data->>'userId') as readers
        from fionova.reader_events
        where owner_id = '' and (data->>'day') >= ?
        group by 1 order by 2 desc, 1 limit 20
        """,
        rs -> {
          readers.put(rs.getString("article"), rs.getInt("readers"));
        },
        LocalDate.now(ContentService.ZONE).minusDays(6).toString());
    // Os mais lidos vêm primeiro; sem atividade, usa as últimas matérias confirmadas.
    var candidates = new LinkedHashSet<String>(readers.keySet());
    store
        .query(content.base(false).orderBy("publishedAt", Query.Direction.DESCENDING).limit(3))
        .forEach(d -> candidates.add(d.getId()));
    var result = new ArrayList<Map<String, Object>>();
    var eligible = new HashMap<String, DocumentSnapshot>();
    store
        .query(
            content
                .base(false)
                .whereIn(FieldPath.documentId(), List.copyOf(candidates))
                .select("title"))
        .forEach(article -> eligible.put(article.getId(), article));
    for (String id : candidates) {
      var a = eligible.get(id);
      if (a != null)
        result.add(
            Map.of(
                "articleId",
                id,
                "title",
                a.getString("title"),
                "readers",
                readers.getOrDefault(id, 0)));
      if (result.size() == 3) break;
    }
    return result;
  }

  /** Cópia retomável; origem continua intacta até todos os lotes terem sido importados. */
  public void mergeAnonymous(String source, String target) {
    if (source == null || source.equals(target)) return;
    var original = identities.user(source);
    if (original.getString("email") != null) return;
    var dest = identities.user(target);
    for (var doc : store.query(collection(source, "saved"))) {
      store.transaction(
          tx -> {
            var ref = collection(target, "saved").document(doc.getId());
            var current = await(tx.get(ref));
            var data = new HashMap<>(doc.getData());
            if (current.exists()) {
              data.put(
                  "progress", Math.max(doc.getDouble("progress"), current.getDouble("progress")));
              data.put(
                  "archived",
                  Boolean.TRUE.equals(doc.getBoolean("archived"))
                      || Boolean.TRUE.equals(current.getBoolean("archived")));
              data.put("savedAt", current.getInstant("savedAt"));
            }
            tx.set(ref, data);
            return null;
          });
    }
    jdbc.update(
        "insert into fionova.user_audio_playlist (user_id, article_id, added_at)"
            + " select ?, article_id, added_at from fionova.user_audio_playlist where user_id = ?"
            + " on conflict do nothing",
        target,
        source);
    if (dest.getString("prefs") == null && original.getString("prefs") != null)
      await(
          identities
              .userRef(target)
              .update(
                  map(
                      "prefs",
                      original.getString("prefs"),
                      "following",
                      original.get("following"))));
    for (var doc : store.query(collection(source, "alerts")))
      await(
          collection(target, "alerts")
              .document(doc.getId())
              .set(doc.getData(), SetOptions.merge()));
  }

  public void removePush(String user, String token) {
    store.transaction(
        tx -> {
          var ref = store.doc("pushTokens", hash(token));
          var doc = await(tx.get(ref));
          if (doc.exists() && user.equals(doc.getString("userId"))) tx.delete(ref);
          return null;
        });
  }
}
