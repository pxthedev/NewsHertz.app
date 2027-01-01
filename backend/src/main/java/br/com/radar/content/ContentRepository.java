package br.com.radar.content;

import static br.com.radar.common.PostgresStore.*;
import static br.com.radar.content.ContentModels.*;

import br.com.radar.common.*;
import br.com.radar.common.PostgresStore.*;
import com.fasterxml.jackson.databind.node.ObjectNode;
import java.nio.charset.StandardCharsets;
import java.text.Normalizer;
import java.time.*;
import java.util.*;
import org.springframework.stereotype.Repository;

@Repository
public class ContentRepository {
  private final PostgresStore store;
  private final JsonStore json;
  private final ContentCache cache;

  public ContentRepository(PostgresStore store, JsonStore json, ContentCache cache) {
    this.store = store;
    this.json = json;
    this.cache = cache;
  }

  public Article decode(DocumentSnapshot doc) {
    return json.read(doc.getString("payload"), Article.class);
  }

  public Article find(String id) {
    var doc = store.get(store.doc("articles", id));
    require(doc);
    return decode(doc);
  }

  public boolean bodyMissing(String id) {
    var doc = store.get(store.doc("articles", id));
    return doc.exists() && decode(doc).body().isBlank();
  }

  public void fillImportedBody(String id, String body, int readingMinutes, String synopsis) {
    var ref = store.doc("articles", id);
    store.transaction(
        tx -> {
          var doc = await(tx.get(ref));
          if (!doc.exists() || !decode(doc).body().isBlank()) return null;
          var payload = json.read(doc.getString("payload"), ObjectNode.class);
          payload.put("body", body);
          payload.put("readingMinutes", readingMinutes);
          if (synopsis != null && !synopsis.isBlank()) {
            var summary = payload.putArray("summary");
            summary.add(synopsis);
            tx.update(ref, "synopsisAt", time(Instant.now()));
          }
          tx.update(ref, "payload", json.write(payload));
          return null;
        });
    cache.markChanged();
  }

  /** Matéria já importada: guarda o original e, se vier, o título em português corrigido. */
  public void repairTranslation(String id, Original original, String title) {
    var ref = store.doc("articles", id);
    store.transaction(
        tx -> {
          var doc = await(tx.get(ref));
          if (!doc.exists()) return null;
          var payload = json.read(doc.getString("payload"), ObjectNode.class);
          var node = payload.putObject("original");
          node.put("title", original.title());
          if (original.synopsis() != null) node.put("synopsis", original.synopsis());
          if (title != null) {
            payload.put("title", title);
            tx.update(ref, "title", title);
          }
          tx.update(ref, "payload", json.write(payload));
          return null;
        });
    cache.markChanged();
  }

  public void markSynopsisGenerated(String id) {
    await(store.doc("articles", id).update("synopsisAt", time(Instant.now())));
  }

  /** Troca o primeiro ponto do resumo pela sinopse gerada e marca a matéria como resumida. */
  public void replaceSynopsis(String id, String synopsis) {
    var ref = store.doc("articles", id);
    store.transaction(
        tx -> {
          var doc = await(tx.get(ref));
          if (!doc.exists()) return null;
          var payload = json.read(doc.getString("payload"), ObjectNode.class);
          var current = payload.path("summary");
          var summary = payload.putArray("summary");
          summary.add(synopsis);
          for (int i = 1; i < current.size(); i++) summary.add(current.get(i));
          tx.update(ref, "payload", json.write(payload));
          tx.update(ref, "synopsisAt", time(Instant.now()));
          return null;
        });
    cache.markChanged();
  }

  /** Matérias dos últimos dias, das mais novas para as mais antigas. */
  public List<Article> since(Instant from, int limit) {
    return store
        .query(ordered(base(true).whereGreaterThan("publishedAt", time(from))).limit(limit))
        .stream()
        .map(this::decode)
        .toList();
  }

  /** Acrescenta à matéria as empresas que ela cita, para o filtro por empresa. */
  public void addCompanies(String id, List<Entity> found) {
    var ref = store.doc("articles", id);
    store.transaction(
        tx -> {
          var doc = await(tx.get(ref));
          if (!doc.exists()) return null;
          var entities = Companies.merge(decode(doc).entities(), found);
          var payload = json.read(doc.getString("payload"), ObjectNode.class);
          var list = payload.putArray("entities");
          for (var e : entities)
            list.addObject().put("type", e.type()).put("id", e.id()).put("name", e.name());
          tx.update(
              ref,
              map(
                  "payload",
                  json.write(payload),
                  "entityIds",
                  entities.stream().map(Entity::id).toList(),
                  "companyKeys",
                  companyKeys(entities),
                  "entities",
                  metadata(entities)));
          return null;
        });
    cache.markChanged();
  }

  private static List<String> companyKeys(List<Entity> entities) {
    var keys = new LinkedHashSet<String>();
    for (var e : entities)
      if (e.type().equals("company")) {
        keys.add(fold(e.id()));
        keys.add(fold(e.name()));
      }
    return new ArrayList<>(keys);
  }

  private static List<Map<String, String>> metadata(List<Entity> entities) {
    return entities.stream()
        .map(e -> Map.of("id", e.id(), "name", e.name(), "type", e.type()))
        .toList();
  }

  /** A matéria já passou pela avaliação de tema (AiRelevance). */
  public void markRelevanceChecked(String id) {
    await(store.doc("articles", id).update("relevanceAt", time(Instant.now())));
  }

  /** Matérias coletadas de um tópico que ainda não passaram pela avaliação de tema. */
  public List<Article> relevanceBacklog(String category, int limit, Duration maxAge) {
    return relevanceBacklog(
        store.collection("articles").whereEqualTo("category", category), limit, maxAge);
  }

  /** O mesmo para um veículo inteiro, menos o tópico IA, que tem regras próprias. */
  public List<Article> relevanceBacklogFrom(String sourceUrls, int limit, Duration maxAge) {
    return relevanceBacklog(
            store.collection("articles").wherePrimaryArticleSourceMatches(sourceUrls),
            limit,
            maxAge)
        .stream()
        .filter(article -> !"ia".equals(article.category()))
        .toList();
  }

  private List<Article> relevanceBacklog(Query query, int limit, Duration maxAge) {
    return store
        .query(
            query
                .whereEqualTo("confirmed", true) // rumores têm o próprio filtro
                .whereEqualTo("relevanceAt", null)
                .whereGreaterThan("publishedAt", time(Instant.now().minus(maxAge)))
                .orderBy("publishedAt", Query.Direction.DESCENDING)
                .limit(limit * 4))
        .stream()
        .filter(doc -> doc.getId().startsWith("rss-"))
        .limit(limit)
        .map(this::decode)
        .toList();
  }

  /** Tira a matéria do feed e da busca sem apagar: quem salvou continua abrindo. */
  public void hide(String id) {
    await(store.doc("articles", id).update("hiddenAt", time(Instant.now())));
    cache.markChanged();
  }

  public void recategorize(String id, String category) {
    var ref = store.doc("articles", id);
    store.transaction(
        tx -> {
          var doc = await(tx.get(ref));
          if (!doc.exists()) return null;
          var payload = json.read(doc.getString("payload"), ObjectNode.class);
          payload.put("category", category);
          tx.update(ref, map("payload", json.write(payload), "category", category));
          return null;
        });
    cache.markChanged();
  }

  public void markSynopsisTried(String id) {
    await(store.doc("articles", id).update("synopsisTriedAt", time(Instant.now())));
  }

  /**
   * Matérias importadas por RSS nos últimos dias que ainda não têm sinopse gerada, das mais novas
   * para as mais antigas. Tentativas que falharam só voltam depois de {@code retryAfter}.
   */
  public List<Article> synopsisBacklog(int limit, Duration maxAge, Duration retryAfter) {
    var now = Instant.now();
    return store
        .query(
            store
                .collection("articles")
                .whereEqualTo("synopsisAt", null)
                .whereGreaterThan("publishedAt", time(now.minus(maxAge)))
                .orderBy("publishedAt", Query.Direction.DESCENDING)
                .limit(limit * 4))
        .stream()
        .filter(doc -> doc.getId().startsWith("rss-"))
        .filter(
            doc -> {
              var tried = doc.getInstant("synopsisTriedAt");
              return tried == null || instant(tried).isBefore(now.minus(retryAfter));
            })
        .limit(limit)
        .map(this::decode)
        .toList();
  }

  /**
   * Matérias dos últimos dias que a busca de imagem de capa ainda não visitou, das mais novas para
   * as mais antigas.
   */
  public List<Article> imageBacklog(int limit, Duration maxAge) {
    return store
        .query(
            store
                .collection("articles")
                .whereEqualTo("imageCheckedAt", null)
                .whereGreaterThan("publishedAt", time(Instant.now().minus(maxAge)))
                .orderBy("publishedAt", Query.Direction.DESCENDING)
                .limit(limit))
        .stream()
        .map(this::decode)
        .toList();
  }

  /**
   * Grava a imagem de capa achada e a segunda opção (sem trocar uma capa que já exista) e marca a
   * matéria como vista.
   */
  public void fillImage(String id, String imageUrl, String fallbackUrl) {
    var ref = store.doc("articles", id);
    store.transaction(
        tx -> {
          var doc = await(tx.get(ref));
          if (!doc.exists()) return null;
          if (imageUrl != null && decode(doc).imageUrl() == null) {
            var payload = json.read(doc.getString("payload"), ObjectNode.class);
            payload.put("imageUrl", imageUrl);
            if (fallbackUrl != null) payload.put("imageFallbackUrl", fallbackUrl);
            tx.update(ref, "payload", json.write(payload));
          }
          tx.update(ref, "imageCheckedAt", time(Instant.now()));
          return null;
        });
    cache.markChanged();
  }

  /** Matérias importadas nos últimos dias em que ainda não se procurou vídeo. */
  public List<Article> videoBacklog(int limit, Duration maxAge) {
    return store
        .query(
            store
                .collection("articles")
                .whereEqualTo("videoCheckedAt", null)
                .whereEqualTo("confirmed", true) // posts de rumor não têm página de veículo
                .whereEqualTo("hiddenAt", null)
                .whereGreaterThan("publishedAt", time(Instant.now().minus(maxAge)))
                .orderBy("publishedAt", Query.Direction.DESCENDING)
                .limit(limit * 4))
        .stream()
        .filter(doc -> doc.getId().startsWith("rss-"))
        .limit(limit)
        .map(this::decode)
        .toList();
  }

  /** Grava o vídeo achado (ou nenhum) e marca a matéria como vista. */
  public void fillVideo(String id, Video video) {
    var ref = store.doc("articles", id);
    boolean added =
        store.transaction(
            tx -> {
              var doc = await(tx.get(ref));
              if (!doc.exists()) return false;
              boolean fresh = video != null && decode(doc).video() == null;
              if (fresh) {
                var payload = json.read(doc.getString("payload"), ObjectNode.class);
                payload.set("video", json.read(json.write(video), ObjectNode.class));
                tx.update(ref, "payload", json.write(payload));
              }
              tx.update(ref, "videoCheckedAt", time(Instant.now()));
              return fresh;
            });
    if (added) cache.markChanged();
  }

  public List<Article> byIds(List<String> ids) {
    if (ids.size() > 100) throw ApiException.invalid("Busque até 100 matérias de cada vez.");
    if (ids.isEmpty()) return List.of();
    var refs =
        ids.stream()
            .distinct()
            .map(id -> store.doc("articles", id))
            .toArray(DocumentReference[]::new);
    return await(store.getAll(refs)).stream()
        .filter(DocumentSnapshot::exists)
        .map(this::decode)
        .toList();
  }

  /**
   * Veículos autorizados (do Brasil e de fora) ou o post do X ou do Bluesky de um rumor de
   * tecnologia (possível furo).
   */
  static final String FEED_SOURCES =
      "(?:"
          + BrazilianPublishers.URL_PATTERN
          + ")|(?:"
          + ForeignPublishers.URL_PATTERN
          + ")|^https://x\\.com/[A-Za-z0-9_]{1,15}/status/[0-9]{1,30}$"
          + "|^https://bsky\\.app/profile/[A-Za-z0-9.-]{3,253}/post/[a-z0-9]{1,20}$";

  public Query base(boolean rumors) {
    Query q =
        store
            .collection("articles")
            .wherePrimaryArticleSourceMatches(FEED_SOURCES)
            .whereArticleHasBodyOrSynopsis()
            .whereEqualTo("hiddenAt", null)
            .whereLessThanOrEqualTo("publishedAt", time(Instant.now()));
    return rumors ? q : q.whereEqualTo("confirmed", true);
  }

  private Query ordered(Query q) {
    return q.orderBy("publishedAt", Query.Direction.DESCENDING)
        .orderBy(FieldPath.documentId(), Query.Direction.DESCENDING);
  }

  private List<Query> queries(
      String user,
      String filter,
      boolean rumors,
      String category,
      String company,
      List<String> topics) {
    if (!List.of("for-you", "urgent", "following").contains(filter))
      throw ApiException.invalid("Escolha um filtro de feed válido.");
    Query q = base(rumors);
    if (category != null) q = q.whereEqualTo("category", category);
    if (company != null && !company.isBlank())
      q = q.whereArrayContains("companyKeys", fold(company));
    if (filter.equals("urgent")) q = q.whereIn("urgency", List.of("important", "urgent"));
    if (!filter.equals("following")) {
      // Para você e Urgente mostram só os tópicos que a pessoa segue; sem tópicos, mostra tudo.
      // A página de um tópico (category) já filtra por ele.
      if (category == null && !topics.isEmpty())
        q = q.whereIn("category", topics.stream().distinct().toList());
      return List.of(q);
    }
    var u = store.get(store.doc("users", user));
    var follows = u.exists() ? u.get("following") : null;
    List<?> entities = follows instanceof List<?> list ? list : List.of();
    var queries = new ArrayList<Query>();
    if (!topics.isEmpty()) queries.add(q.whereIn("category", topics.stream().distinct().toList()));
    for (int i = 0; i < entities.size(); i += 30)
      queries.add(
          q.whereArrayContainsAny(
              "entityIds", entities.subList(i, Math.min(i + 30, entities.size()))));
    return queries;
  }

  private Query cursor(Query q, String cursor) {
    if (cursor == null) return q;
    try {
      if (cursor.length() > 500) throw new IllegalArgumentException();
      String[] parts =
          new String(Base64.getUrlDecoder().decode(cursor), StandardCharsets.UTF_8)
              .split("\\|", -1);
      if (parts.length != 2 || !parts[1].matches("[a-z0-9-]{1,100}"))
        throw new IllegalArgumentException();
      return q.startAfter(time(Instant.parse(parts[0])), parts[1]);
    } catch (Exception e) {
      throw ApiException.invalid("O cursor é inválido. Atualize a lista.");
    }
  }

  /** Matérias guardadas do topo de cada feed (a página do app tem 20). */
  static final int RECENT = 41;

  /**
   * Topo do feed "Para você" ou "Urgente". É igual para todos que seguem os mesmos tópicos, então
   * uma consulta atende todos dentro da janela do {@link ContentCache}; matéria nova limpa o cache.
   * A primeira página e o contador de novas saem da mesma lista e nunca se contradizem.
   */
  private List<Article> recent(String user, String filter, boolean rumors, List<String> topics) {
    return cache.feed(
        filter + ":" + rumors + ":" + new TreeSet<>(topics),
        () ->
            store
                .query(
                    ordered(queries(user, filter, rumors, null, null, topics).getFirst())
                        .limit(RECENT))
                .stream()
                .map(this::decode)
                .toList());
  }

  public Page<Article> feed(
      String user,
      String filter,
      boolean rumors,
      String category,
      String company,
      String cursor,
      int limit,
      List<String> topics) {
    if (cursor == null
        && category == null
        && (company == null || company.isBlank())
        && !filter.equals("following")
        && limit < RECENT) return page(recent(user, filter, rumors, topics), limit);
    var unique = new HashMap<String, Article>();
    // Validar cursor também quando o usuário ainda não segue nada.
    if (cursor != null) cursor(ordered(base(rumors)), cursor);
    for (Query query : queries(user, filter, rumors, category, company, topics))
      for (var doc : store.query(cursor(ordered(query), cursor).limit(limit + 1)))
        unique.put(doc.getId(), decode(doc));
    var ordered =
        unique.values().stream()
            .sorted(
                Comparator.comparing(Article::publishedAt).thenComparing(Article::id).reversed())
            .toList();
    return page(ordered, limit);
  }

  private static Page<Article> page(List<Article> ordered, int limit) {
    boolean more = ordered.size() > limit;
    var items = ordered.subList(0, Math.min(limit, ordered.size()));
    String next = null;
    if (more) {
      var last = items.getLast();
      next =
          Base64.getUrlEncoder()
              .withoutPadding()
              .encodeToString(
                  (last.publishedAt() + "|" + last.id()).getBytes(StandardCharsets.UTF_8));
    }
    return new Page<>(items, next);
  }

  public int newCount(
      String user, String filter, boolean rumors, Instant since, List<String> topics) {
    if (!filter.equals("following")) {
      var recent = recent(user, filter, rumors, topics);
      int newer = (int) recent.stream().filter(a -> a.publishedAt().isAfter(since)).count();
      // Só vai ao banco se a lista guardada não alcança a data pedida.
      if (newer < RECENT) return newer;
    }
    var queries = queries(user, filter, rumors, null, null, topics);
    if (queries.size() == 1)
      return Math.toIntExact(
          await(queries.getFirst().whereGreaterThan("publishedAt", time(since)).count().get())
              .getCount());
    var ids = new HashSet<String>();
    for (var q : queries)
      for (var doc :
          store.query(q.whereGreaterThan("publishedAt", time(since)).select(new String[0])))
        ids.add(doc.getId());
    return ids.size();
  }

  public List<Article> search(String term, boolean rumors) {
    String normalized = fold(term);
    if (normalized.length() < 2) return List.of();
    String first = normalized.split("[^a-z0-9]+")[0];
    if (first.isBlank()) return List.of();
    // Busca lexical indexada com GIN/JSONB, preservando os termos do contrato da API.
    return store
        .query(ordered(base(rumors).whereArrayContains("searchTerms", first)).limit(200))
        .stream()
        .map(this::decode)
        .filter(
            a ->
                fold(a.title()
                        + " "
                        + String.join(" ", a.summary())
                        + " "
                        + a.entities().stream().map(Entity::name).reduce("", (x, y) -> x + " " + y))
                    .contains(normalized))
        .limit(50)
        .toList();
  }

  public void save(Article a) {
    write(a);
    cache.invalidateAll();
  }

  /** Matéria vinda da coleta: entra no feed na próxima renovação, sem esvaziar o cache. */
  public void saveCollected(Article a) {
    write(a);
    cache.markChanged();
  }

  private void write(Article a) {
    if (a.sourceCount() < a.sources().size())
      throw ApiException.invalid("O total de fontes não pode ser menor que a lista de fontes.");
    if (a.entities().stream().map(Entity::id).distinct().count() != a.entities().size())
      throw ApiException.invalid("Remova as entidades duplicadas.");
    var terms = new LinkedHashSet<String>();
    String search =
        fold(
            a.title()
                + " "
                + String.join(" ", a.summary())
                + " "
                + a.entities().stream().map(Entity::name).reduce("", (x, y) -> x + " " + y));
    for (String word : search.split("[^a-z0-9]+")) {
      if (word.length() < 2) continue;
      terms.add(word);
      for (int i = 2; i <= Math.min(word.length(), 24); i++) terms.add(word.substring(0, i));
      if (terms.size() > 2000) break;
    }
    await(
        store
            .doc("articles", a.id())
            .set(
                map(
                    "payload",
                    json.write(a),
                    "title",
                    a.title(),
                    "category",
                    a.category(),
                    "confirmed",
                    a.confirmed(),
                    "urgency",
                    a.urgency(),
                    "firstInBrazil",
                    a.firstInBrazil(),
                    "leadMinutes",
                    a.leadMinutes(),
                    "publishedAt",
                    time(a.publishedAt()),
                    "trendingTag",
                    a.trendingTag(),
                    "entityIds",
                    a.entities().stream().map(Entity::id).toList(),
                    "companyKeys",
                    companyKeys(a.entities()),
                    "searchTerms",
                    new ArrayList<>(terms),
                    "entities",
                    metadata(a.entities()))));
  }

  public void delete(String id) {
    var ref = store.doc("articles", id);
    store.transaction(
        tx -> {
          require(await(tx.get(ref)));
          tx.delete(ref);
          return null;
        });
    cache.invalidateAll();
  }

  public LiveEvent live(String id) {
    var doc = store.get(store.doc("liveEvents", id));
    require(doc);
    return json.read(doc.getString("payload"), LiveEvent.class);
  }

  public void saveLive(LiveEvent e) {
    if (!e.endsAt().isAfter(e.startsAt()))
      throw ApiException.invalid("O término deve ser depois do início.");
    var ordered =
        new LiveEvent(
            e.id(),
            e.title(),
            e.headline(),
            e.startsAt(),
            e.endsAt(),
            e.updates().stream().sorted(Comparator.comparing(LiveUpdate::at).reversed()).toList());
    await(store.doc("liveEvents", e.id()).set(Map.of("payload", json.write(ordered))));
  }

  public void deleteLive(String id) {
    var ref = store.doc("liveEvents", id);
    store.transaction(
        tx -> {
          require(await(tx.get(ref)));
          tx.delete(ref);
          return null;
        });
  }

  public static String fold(String value) {
    return Normalizer.normalize(value, Normalizer.Form.NFD)
        .replaceAll("\\p{M}", "")
        .toLowerCase(Locale.ROOT)
        .trim();
  }
}
