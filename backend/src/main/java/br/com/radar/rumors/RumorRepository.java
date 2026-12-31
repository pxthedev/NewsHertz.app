package br.com.radar.rumors;

import static br.com.radar.common.PostgresStore.*;

import br.com.radar.common.ApiException;
import br.com.radar.common.PostgresStore;
import br.com.radar.common.PostgresStore.DocumentSnapshot;
import br.com.radar.common.PostgresStore.FieldPath;
import br.com.radar.common.PostgresStore.Query;
import br.com.radar.common.PostgresStore.SetOptions;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.Instant;
import java.util.*;
import org.springframework.stereotype.Repository;

/** Rumores guardados na tabela fionova.rumors (um documento por post do X ou do Bluesky). */
@Repository
public class RumorRepository {
  public static final String RUMOR = "rumor";
  public static final String SCOOP = "furo";
  public static final String EXPIRED = "expirado";
  public static final String DISCARDED = "descartado";

  /** Id de rumor: post do X ({@code x-123}) ou do Bluesky ({@code bs-} e o hash do endereço). */
  public static final String ID = "x-\\d{1,30}|bs-[0-9a-f]{24}";

  public static final String STATUS = RUMOR + "|" + SCOOP + "|" + EXPIRED + "|" + DISCARDED;

  public record Author(String username, String name, boolean verified, String image, String url) {}

  /** Matéria que confirmou o rumor. */
  public record Confirmation(
      String articleId, String title, String outlet, String url, Instant publishedAt) {}

  public record Rumor(
      String id,
      String text,
      String url,
      Author author,
      Instant postedAt,
      String category,
      int confidence,
      List<String> signals,
      boolean watchedSource,
      long likes,
      long reposts,
      String status,
      Confirmation confirmation,
      Long leadMinutes) {}

  public record Page(List<Rumor> items, String nextCursor) {}

  /** Placar de uma conta: quantos rumores dela viraram furo. */
  public record SourceScore(
      Author author, int rumors, int scoops, int open, double hitRate, Long medianLeadMinutes) {}

  private final PostgresStore store;

  public RumorRepository(PostgresStore store) {
    this.store = store;
  }

  public static String id(String tweetId) {
    return Network.X.prefix + tweetId;
  }

  /** O endereço at:// tem caracteres que não cabem no id de uma matéria; o hash cabe. */
  public static String blueskyId(String uri) {
    return Network.BLUESKY.prefix + hash(uri).substring(0, 24);
  }

  public boolean exists(String id) {
    return store.get(store.doc("rumors", id)).exists();
  }

  public void save(String id, Map<String, Object> data) {
    await(store.doc("rumors", id).set(data));
  }

  public void merge(String id, Map<String, Object> data) {
    await(store.doc("rumors", id).set(data, SetOptions.merge()));
  }

  public DocumentSnapshot raw(String id) {
    var doc = store.get(store.doc("rumors", id));
    require(doc);
    return doc;
  }

  public Rumor find(String id) {
    return decode(raw(id));
  }

  /**
   * Rumores ainda sem confirmação postados depois de {@code since}, do mais antigo ao mais novo.
   */
  public List<DocumentSnapshot> open(Instant since, int limit) {
    return store.query(
        store
            .collection("rumors")
            .whereEqualTo("status", RUMOR)
            .whereGreaterThanOrEqualTo("postedAt", time(since))
            .orderBy("postedAt")
            .limit(limit));
  }

  /** Rumores de qualquer situação postados depois de {@code since}. */
  public List<DocumentSnapshot> recent(Instant since, int limit) {
    return store.query(
        store
            .collection("rumors")
            .whereGreaterThanOrEqualTo("postedAt", time(since))
            .orderBy("postedAt", Query.Direction.DESCENDING)
            .limit(limit));
  }

  /** Rumores abertos postados antes de {@code before}: passaram da janela e não se confirmaram. */
  public List<DocumentSnapshot> stale(Instant before, int limit) {
    return store.query(
        store
            .collection("rumors")
            .whereEqualTo("status", RUMOR)
            .whereLessThan("postedAt", time(before))
            .limit(limit));
  }

  public Page list(String status, String category, String cursor, int limit) {
    Query q = store.collection("rumors");
    if (status != null) {
      if (!status.matches(STATUS)) throw ApiException.invalid("Escolha um status válido.");
      q = q.whereEqualTo("status", status);
    } else {
      // Sem filtro: rumores em aberto e furos; descartados e expirados ficam de fora.
      q = q.whereIn("status", List.of(RUMOR, SCOOP));
    }
    if (category != null && !category.isBlank()) q = q.whereEqualTo("category", category);
    q =
        q.orderBy("postedAt", Query.Direction.DESCENDING)
            .orderBy(FieldPath.documentId(), Query.Direction.DESCENDING);
    if (cursor != null) q = startAfter(q, cursor);
    var docs = store.query(q.limit(limit + 1));
    var items = docs.stream().limit(limit).map(RumorRepository::decode).toList();
    String next = null;
    if (docs.size() > limit) {
      var last = items.getLast();
      next =
          Base64.getUrlEncoder()
              .withoutPadding()
              .encodeToString((last.postedAt() + "|" + last.id()).getBytes(StandardCharsets.UTF_8));
    }
    return new Page(items, next);
  }

  private static Query startAfter(Query q, String cursor) {
    try {
      if (cursor.length() > 500) throw new IllegalArgumentException();
      String[] parts =
          new String(Base64.getUrlDecoder().decode(cursor), StandardCharsets.UTF_8)
              .split("\\|", -1);
      if (parts.length != 2 || !parts[1].matches(ID)) throw new IllegalArgumentException();
      return q.startAfter(time(Instant.parse(parts[0])), parts[1]);
    } catch (Exception e) {
      throw ApiException.invalid("O cursor é inválido. Atualize a lista.");
    }
  }

  /** Placar das contas nos últimos {@code days} dias, das que mais deram furo para as que menos. */
  public List<SourceScore> sources(int days, int minRumors) {
    var docs =
        store.query(
            store
                .collection("rumors")
                .whereIn("status", List.of(RUMOR, SCOOP, EXPIRED))
                .whereGreaterThanOrEqualTo(
                    "postedAt", time(Instant.now().minus(Duration.ofDays(days))))
                .limit(10_000));
    var byAuthor = new LinkedHashMap<String, List<Rumor>>();
    for (var doc : docs) {
      var rumor = decode(doc);
      byAuthor
          .computeIfAbsent(
              rumor.author().username().toLowerCase(Locale.ROOT), k -> new ArrayList<>())
          .add(rumor);
    }
    var scores = new ArrayList<SourceScore>();
    for (var rumors : byAuthor.values()) {
      if (rumors.size() < minRumors) continue;
      int scoops = 0, open = 0;
      var leads = new ArrayList<Long>();
      for (var r : rumors) {
        if (SCOOP.equals(r.status())) {
          scoops++;
          if (r.leadMinutes() != null) leads.add(r.leadMinutes());
        } else if (RUMOR.equals(r.status())) open++;
      }
      int decided = rumors.size() - open;
      double hitRate = decided == 0 ? 0 : Math.round(1000.0 * scoops / decided) / 1000.0;
      Collections.sort(leads);
      Long median = leads.isEmpty() ? null : leads.get(leads.size() / 2);
      scores.add(
          new SourceScore(
              rumors.getFirst().author(), rumors.size(), scoops, open, hitRate, median));
    }
    scores.sort(
        Comparator.comparingInt(SourceScore::scoops)
            .thenComparingDouble(SourceScore::hitRate)
            .thenComparingInt(SourceScore::rumors)
            .reversed());
    return scores;
  }

  @SuppressWarnings("unchecked")
  static Rumor decode(DocumentSnapshot doc) {
    var author = doc.get("author") instanceof Map<?, ?> m ? (Map<String, Object>) m : Map.of();
    String username = String.valueOf(author.getOrDefault("username", ""));
    Confirmation confirmation = null;
    if (doc.get("confirmation") instanceof Map<?, ?> c) {
      var data = (Map<String, Object>) c;
      confirmation =
          new Confirmation(
              (String) data.get("articleId"),
              (String) data.get("title"),
              (String) data.get("outlet"),
              (String) data.get("url"),
              data.get("publishedAt") == null
                  ? null
                  : Instant.parse(data.get("publishedAt").toString()));
    }
    List<String> signals =
        doc.get("signals") instanceof List<?> list
            ? list.stream().map(String::valueOf).toList()
            : List.of();
    return new Rumor(
        doc.getId(),
        doc.getString("text"),
        doc.getString("url"),
        new Author(
            username,
            (String) author.get("name"),
            Boolean.TRUE.equals(author.get("verified")),
            (String) author.get("image"),
            Network.of(doc.getId()).profile(username)),
        doc.getInstant("postedAt"),
        doc.getString("category"),
        Math.toIntExact(Objects.requireNonNullElse(doc.getLong("confidence"), 0L)),
        signals,
        Boolean.TRUE.equals(doc.getBoolean("watchedSource")),
        Objects.requireNonNullElse(doc.getLong("likes"), 0L),
        Objects.requireNonNullElse(doc.getLong("reposts"), 0L),
        doc.getString("status"),
        confirmation,
        doc.getLong("leadMinutes"));
  }
}
