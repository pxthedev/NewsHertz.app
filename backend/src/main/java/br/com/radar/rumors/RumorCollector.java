package br.com.radar.rumors;

import static br.com.radar.common.PostgresStore.*;

import br.com.radar.common.PostgresStore;
import br.com.radar.common.PostgresStore.SetOptions;
import java.time.Duration;
import java.time.Instant;
import java.util.*;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

/**
 * Busca no X e no Bluesky os posts de rumor de tecnologia e guarda os que passam no {@link
 * RumorFilter}.
 *
 * <p>No X são duas buscas: as contas de vazadores e jornalistas que costumam dar furo
 * (X_RUMOR_ACCOUNTS) e uma busca aberta por palavras de rumor + marcas de tecnologia
 * (X_RUMORS_QUERY). Cada busca guarda o último post lido para a próxima rodada pedir só os novos.
 *
 * <p>No Bluesky, só as contas de BLUESKY_RUMOR_ACCOUNTS: a busca aberta de lá traz quase só robôs
 * repetindo manchetes. São jornalistas que também conversam sobre tecnologia, então deles só entra
 * post com sinal de rumor.
 */
@Component
public class RumorCollector {
  private static final Logger LOG = LoggerFactory.getLogger(RumorCollector.class);

  /** Vazadores e jornalistas de tecnologia conhecidos por antecipar lançamentos. */
  static final String DEFAULT_ACCOUNTS =
      "markgurman,mingchikuo,evleaks,OnLeaks,UniverseIce,Tech_Reve,MaxJmb,Za_Raczke,"
          + "billbil_kun,MajinBuOfficial,tomwarren,zacbowden,_h0x0d_,kopite7kimi,ShrimpApplePro";

  static final String DEFAULT_QUERY =
      "(rumor OR rumors OR rumores OR leak OR leaked OR vazou OR vazamento OR \"segundo fontes\""
          + " OR \"according to sources\" OR \"sources say\" OR reportedly OR insider OR exclusive)"
          + " (Apple OR iPhone OR Samsung OR Galaxy OR Pixel OR Google OR OpenAI OR GPT OR Nvidia"
          + " OR Microsoft OR Xbox OR PlayStation OR Nintendo OR Meta OR Tesla OR SpaceX OR Xiaomi)"
          + " -is:retweet -is:reply -is:nullcast (lang:pt OR lang:en)";

  /** Jornalistas e vazadores que postam no Bluesky (conferidos em dezembro de 2026). */
  static final String DEFAULT_BLUESKY_ACCOUNTS =
      "markgurman.bsky.social,tomwarren.co.uk,jasonschreier.bsky.social,"
          + "billbil-kun.bsky.social,sonnydickson.bsky.social,phantomofearth.bsky.social";

  /** Só posts recentes: na primeira rodada, rumor velho não entra no feed. */
  static final Duration BLUESKY_WINDOW = Duration.ofDays(3);

  private static final String SUFFIX = "-is:retweet -is:reply -is:nullcast";

  public record Stats(int found, int known, int rejected, int saved, List<String> errors) {}

  private final XClient x;
  private final BlueskyClient bluesky;
  private final RumorRepository rumors;
  private final RumorArticles feed;
  private final PhotoTranscriber photos;
  private final PostgresStore store;
  private final List<String> accounts;
  private final Set<String> watched;
  private final String query;
  private final int maxResults;
  private final long minLikes;
  private final List<String> blueskyAccounts;

  public RumorCollector(
      XClient x,
      BlueskyClient bluesky,
      RumorRepository rumors,
      RumorArticles feed,
      PhotoTranscriber photos,
      PostgresStore store,
      @Value("${radar.rumors.accounts:}") String accounts,
      @Value("${radar.rumors.query:}") String query,
      @Value("${radar.rumors.max-results:50}") int maxResults,
      @Value("${radar.rumors.min-likes:50}") long minLikes,
      @Value("${radar.rumors.bluesky.enabled:true}") boolean blueskyEnabled,
      @Value("${radar.rumors.bluesky.accounts:}") String blueskyAccounts) {
    this.x = x;
    this.bluesky = bluesky;
    this.rumors = rumors;
    this.feed = feed;
    this.photos = photos;
    this.store = store;
    this.accounts =
        Arrays.stream((accounts.isBlank() ? DEFAULT_ACCOUNTS : accounts).split(","))
            .map(a -> a.strip().replaceFirst("^@", ""))
            .filter(a -> a.matches("\\w{1,15}"))
            .distinct()
            .toList();
    this.watched = new HashSet<>();
    this.accounts.forEach(a -> watched.add(a.toLowerCase(Locale.ROOT)));
    this.query = query.isBlank() ? DEFAULT_QUERY : query.strip();
    this.maxResults = Math.max(10, Math.min(maxResults, 100));
    this.minLikes = Math.max(0, minLikes);
    this.blueskyAccounts =
        blueskyEnabled
            ? Arrays.stream(
                    (blueskyAccounts.isBlank() ? DEFAULT_BLUESKY_ACCOUNTS : blueskyAccounts)
                        .split(","))
                .map(a -> a.strip().replaceFirst("^@", "").toLowerCase(Locale.ROOT))
                .filter(a -> a.matches("[a-z0-9-]+(\\.[a-z0-9-]+)+"))
                .distinct()
                .toList()
            : List.of();
  }

  /** Uma rodada de coleta nas duas redes. Falha de uma não impede a outra. */
  public Stats run() {
    var a = attempt(Network.X, this::runX);
    var b = attempt(Network.BLUESKY, this::runBluesky);
    var errors = new ArrayList<>(a.errors());
    errors.addAll(b.errors());
    return new Stats(
        a.found() + b.found(),
        a.known() + b.known(),
        a.rejected() + b.rejected(),
        a.saved() + b.saved(),
        errors);
  }

  private static Stats attempt(Network network, java.util.function.Supplier<Stats> round) {
    try {
      return round.get();
    } catch (RuntimeException e) {
      LOG.warn("Rumores do {}: rodada falhou: {}", network.label, e.getClass().getSimpleName(), e);
      return new Stats(0, 0, 0, 0, List.of("failed"));
    }
  }

  private Stats runBluesky() {
    int found = 0, known = 0, rejected = 0, saved = 0;
    var errors = new ArrayList<String>();
    var since = Instant.now().minus(BLUESKY_WINDOW);
    for (String account : blueskyAccounts) {
      List<XClient.Post> posts;
      try {
        posts = bluesky.posts(account, 30);
      } catch (BlueskyClient.Failure e) {
        errors.add(e.getMessage());
        LOG.warn("Rumores do Bluesky: {} falhou ({})", account, e.getMessage());
        if (Set.of("bluesky_rate_limited", "interrupted").contains(e.getMessage())) break;
        continue;
      }
      for (var post : posts) {
        if (post.createdAt().isBefore(since)) continue;
        found++;
        String id = RumorRepository.blueskyId(post.id());
        if (rumors.exists(id)) {
          known++;
          continue;
        }
        var verdict = blueskyVerdict(post);
        if (verdict.accepted() && save(id, post, verdict, true)) saved++;
        else rejected++;
      }
    }
    if (!blueskyAccounts.isEmpty())
      LOG.info(
          "Rumores do Bluesky: {} posts lidos, {} já vistos, {} fora do filtro, {} rumores novos",
          found,
          known,
          rejected,
          saved);
    return new Stats(found, known, rejected, saved, errors);
  }

  /** Conta da lista não precisa de curtidas, mas o post precisa de sinal de rumor. */
  static RumorFilter.Verdict blueskyVerdict(XClient.Post post) {
    if (!RumorFilter.classify(post.text(), false, post.likes(), 0).accepted())
      return new RumorFilter.Verdict(null, 0, List.of());
    return RumorFilter.classify(post.text(), true, post.likes(), 0);
  }

  /**
   * O mesmo post já veio pela outra rede: muita gente publica igual no X e no Bluesky. Compara
   * antes de ler as fotos, que custam uma chamada à IA.
   */
  private boolean repeated(String id, XClient.Post post) {
    var since = post.createdAt().minus(BLUESKY_WINDOW);
    for (var doc : rumors.recent(since, 500)) {
      if (Network.of(doc.getId()) == Network.of(id)) continue;
      if (doc.get("text") instanceof String text && samePost(post.text(), text)) return true;
    }
    return false;
  }

  /**
   * Quase todas as palavras do texto mais curto (o Bluesky corta em 300 letras) estão no outro. Usa
   * o texto inteiro: dois vazamentos diferentes do mesmo produto têm as mesmas palavras principais.
   */
  static boolean samePost(String a, String b) {
    var first = RumorFilter.tokens(a.replaceAll("https?://\\S+", " "));
    var second = RumorFilter.tokens(b.replaceAll("https?://\\S+", " "));
    int smaller = Math.min(first.size(), second.size());
    if (smaller < 5) return first.equals(second);
    first.retainAll(second);
    return first.size() >= 0.85 * smaller;
  }

  private Stats runX() {
    if (!x.configured()) {
      LOG.warn("Rumores do X: X_BEARER_TOKEN não definido, coleta ignorada.");
      return new Stats(0, 0, 0, 0, List.of("not_configured"));
    }
    var searches = new ArrayList<String>(XClient.accountQueries(accounts, SUFFIX));
    searches.add(query);
    int found = 0, known = 0, rejected = 0, saved = 0;
    var errors = new ArrayList<String>();
    var cursors = store.doc("system", "rumors-x-cursors");
    var stored = store.get(cursors);
    for (String search : searches) {
      String key = hash(search).substring(0, 16);
      String since = stored.exists() ? stored.getString(key) : null;
      XClient.SearchResult result;
      try {
        result = x.search(search, since, maxResults);
      } catch (XClient.Failure e) {
        errors.add(e.getMessage());
        LOG.warn("Rumores do X: busca falhou ({})", e.getMessage());
        if ("x_rate_limited".equals(e.getMessage())) break;
        continue;
      }
      for (var post : result.posts()) {
        found++;
        String id = RumorRepository.id(post.id());
        if (rumors.exists(id)) {
          known++;
          continue;
        }
        boolean isWatched = watched.contains(post.author().username().toLowerCase(Locale.ROOT));
        var verdict = RumorFilter.classify(post.text(), isWatched, post.likes(), minLikes);
        if (verdict.accepted() && save(id, post, verdict, isWatched)) saved++;
        else rejected++;
      }
      if (result.newestId() != null)
        await(cursors.set(map(key, result.newestId()), SetOptions.merge()));
    }
    var stats = new Stats(found, known, rejected, saved, errors);
    LOG.info(
        "Rumores do X: {} posts lidos, {} já vistos, {} fora do filtro, {} rumores novos",
        found,
        known,
        rejected,
        saved);
    return stats;
  }

  private boolean save(
      String id, XClient.Post post, RumorFilter.Verdict verdict, boolean isWatched) {
    if (repeated(id, post)) return false;
    // Fotos com texto (print de documento, especificação) entram na matéria e na comparação.
    var transcribed = photos.transcribe(post.text(), post.media());
    var photoText = new StringBuilder();
    for (var t : transcribed)
      photoText.append(' ').append(t.description()).append(' ').append(t.text());
    var keys = RumorFilter.keys(post.text() + photoText);
    if (keys.anchors().isEmpty()) return false; // sem marca nem produto não dá para confirmar
    var author = new LinkedHashMap<String, Object>();
    author.put("id", post.author().id());
    author.put("username", post.author().username());
    author.put("name", post.author().name());
    author.put("verified", post.author().verified());
    if (post.author().image() != null) author.put("image", post.author().image());
    var data = new LinkedHashMap<String, Object>();
    data.put(Network.of(id) == Network.X ? "tweetId" : "postUri", post.id());
    data.put("text", post.text().length() > 4000 ? post.text().substring(0, 4000) : post.text());
    data.put("url", post.url());
    data.put("lang", post.lang());
    data.put("author", author);
    data.put("authorKey", post.author().username().toLowerCase(Locale.ROOT));
    data.put("postedAt", time(post.createdAt()));
    data.put("collectedAt", time(Instant.now()));
    data.put("category", verdict.category());
    data.put("confidence", verdict.confidence());
    data.put("signals", verdict.signals());
    data.put("watchedSource", isWatched);
    data.put("likes", post.likes());
    data.put("reposts", post.reposts());
    data.put("keys", keys.keys());
    data.put("anchors", keys.anchors());
    data.put("status", RumorRepository.RUMOR);
    data.put(
        "media", post.media().stream().map(m -> map("type", m.type(), "url", m.url())).toList());
    data.put(
        "photos",
        transcribed.stream()
            .map(t -> map("url", t.imageUrl(), "description", t.description(), "text", t.text()))
            .toList());
    rumors.save(id, data);
    feed.publish(
        id,
        post.text(),
        post.url(),
        post.author().username(),
        post.author().image(),
        verdict.category(),
        post.createdAt(),
        post.media().isEmpty() ? null : post.media().getFirst().url(),
        PhotoTranscriber.bodySection(transcribed));
    return true;
  }
}
