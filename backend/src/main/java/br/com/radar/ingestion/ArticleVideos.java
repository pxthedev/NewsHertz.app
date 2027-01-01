package br.com.radar.ingestion;

import br.com.radar.content.ContentModels.Video;
import br.com.radar.content.ContentRepository;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.net.URI;
import java.util.*;
import java.util.regex.Pattern;
import org.springframework.web.util.HtmlUtils;

/**
 * Acha o vídeo de uma matéria na página do veículo. Vídeo do YouTube toca no app, pelo player
 * oficial; o de player próprio (g1, Band) só ganha o link para assistir no site, porque não temos
 * licença para exibi-lo. Nenhum vídeo passa pelo servidor.
 *
 * <p>Só conta o que a página declara como vídeo da matéria ou incorpora no HTML dela: endereços
 * soltos nos dados da página costumam ser de outras notícias.
 */
public final class ArticleVideos {
  private ArticleVideos() {}

  private static final ObjectMapper JSON = new ObjectMapper();

  static final Pattern YOUTUBE =
      Pattern.compile(
          "(?i)^(?:https?:)?//(?:(?:www\\.|m\\.)?youtube(?:-nocookie)?\\.com/"
              + "(?:embed/|shorts/|live/|watch\\?(?:[^#]*&)?v=)|youtu\\.be/)([A-Za-z0-9_-]{11})(?![A-Za-z0-9_-])");

  private static final Pattern TAG_META = Pattern.compile("(?is)<meta\\b[^>]*>");
  private static final Pattern IFRAME = Pattern.compile("(?is)<iframe\\b[^>]*>");
  private static final Pattern LD_JSON =
      Pattern.compile("(?is)<script\\b[^>]*application/ld\\+json[^>]*>(.*?)</script>");
  private static final Pattern NOT_CONTENT =
      Pattern.compile(
          "(?is)<(script|style|noscript|aside|nav|footer)\\b[^>]*>.*?</\\1>|<!--.*?-->");

  /** Bloco de vídeo do g1: o nome vem antes do identificador. */
  private static final Pattern G1_VIDEO =
      Pattern.compile("(?i)data-video-id=[\"'](\\d{6,12})[\"']");

  private static final Pattern G1_NAME =
      Pattern.compile(
          "(?is)<meta\\s+itemprop=[\"']name[\"']\\s+content=(?:\"([^\"]*)\"|'([^']*)')");

  private static final Pattern G1_TEXT = Pattern.compile("(?i)content-text__container");

  /** Aqui o mesmo vídeo institucional aparece em todas as páginas. */
  private static final Set<String> SAME_VIDEO_EVERYWHERE = Set.of("cartaodevisita.r7.com");

  /**
   * Vídeo achado na página. Com {@code pageTitle}, ele aparece no meio do texto e pode ser só
   * ilustração: vale se o título dele for do mesmo assunto.
   */
  public record Found(Video video, String pageTitle) {
    public boolean needsYouTube() {
      return video.provider().equals("youtube");
    }

    boolean matches(String videoTitle) {
      if (pageTitle == null) return true;
      var words = words(pageTitle);
      words.retainAll(words(videoTitle));
      return words.size() >= 2;
    }

    private static Set<String> words(String title) {
      var words = new HashSet<String>();
      for (String word : ContentRepository.fold(title).split("[^a-z0-9]+"))
        if (word.length() >= 4 && !COMMON.contains(word)) words.add(word);
      return words;
    }
  }

  private static final Set<String> COMMON =
      Set.of(
          "para", "como", "mais", "pela", "pelo", "pode", "sobre", "entre", "depois", "quando",
          "esta", "esse", "essa", "este", "novo", "nova", "veja", "video", "with", "from", "that",
          "this", "what", "when", "your", "will", "have", "2025", "2026", "2027", "2028");

  /** Parágrafos antes do vídeo para ele ainda ser considerado a abertura da matéria. */
  private static final int OPENING = 2;

  /** Vídeo da página, ou null. O do YouTube ainda precisa ser confirmado no YouTube. */
  static Found fromPage(String html, URI page) {
    if (html == null || html.isEmpty() || page.getHost() == null) return null;
    String host = page.getHost().toLowerCase(Locale.ROOT);
    if (SAME_VIDEO_EVERYWHERE.contains(host)) return null;
    var meta = meta(html);
    for (String key : List.of("og:video", "og:video:url", "og:video:secure_url")) {
      var id = youtubeId(meta.get(key));
      if (id.isPresent()) return found(youtube(id.get()));
    }
    var declared = declared(html);
    for (var video : declared)
      for (String field : List.of("embedUrl", "contentUrl")) {
        var id = youtubeId(video.path(field).asText(null));
        if (id.isPresent()) return found(youtube(id.get()));
      }
    String content = NOT_CONTENT.matcher(html).replaceAll(" ");
    var frames = IFRAME.matcher(content);
    while (frames.find()) {
      var attributes = ArticleImages.attributes(frames.group());
      String src = attributes.getOrDefault("src", "");
      if (src.isBlank() || src.startsWith("about:")) src = attributes.getOrDefault("data-src", "");
      // "Vídeos recentes" do canal, igual em todas as matérias do site.
      if (src.contains("playlist=") || src.contains("list=")) continue;
      var id = youtubeId(src);
      if (id.isPresent())
        return new Found(
            youtube(id.get()),
            opens(content, frames.start()) ? null : meta.getOrDefault("og:title", ""));
    }
    if (host.equals("g1.globo.com")) return found(g1(html));
    // Player próprio: só quando o vídeo declarado é a própria matéria.
    String title = ContentRepository.fold(meta.getOrDefault("og:title", ""));
    for (var video : declared) {
      String name = HtmlUtils.htmlUnescape(video.path("name").asText("")).strip();
      if (!name.isEmpty() && ContentRepository.fold(name).equals(title))
        return found(new Video("link", null, page.toString(), shorten(name), null));
    }
    return null;
  }

  private static Found found(Video video) {
    return video == null ? null : new Found(video, null);
  }

  private static boolean opens(String content, int position) {
    int article = content.toLowerCase(Locale.ROOT).indexOf("<article");
    var paragraphs =
        RssFetcher.PARAGRAPH
            .matcher(content)
            .region(article >= 0 && article < position ? article : 0, position);
    int before = 0;
    while (paragraphs.find())
      if (RssFetcher.text(paragraphs.group(1)).length() >= 60 && ++before > OPENING) return false;
    return true;
  }

  static Optional<String> youtubeId(String url) {
    if (url == null) return Optional.empty();
    var matcher = YOUTUBE.matcher(HtmlUtils.htmlUnescape(url).strip());
    if (!matcher.find()) return Optional.empty();
    String id = matcher.group(1);
    return id.equals("videoseries") || id.equals("live_stream")
        ? Optional.empty()
        : Optional.of(id);
  }

  static Video youtube(String id) {
    return new Video("youtube", id, "https://www.youtube.com/watch?v=" + id, null, null);
  }

  /**
   * O g1 põe vídeos relacionados, às vezes de anos atrás, no meio do texto. O que abre a matéria,
   * antes do primeiro parágrafo, é o dela.
   */
  private static Video g1(String html) {
    int article = html.toLowerCase(Locale.ROOT).indexOf("<article");
    if (article < 0) return null;
    var text = G1_TEXT.matcher(html);
    int end = text.find(article) ? text.start() : html.length();
    var video = G1_VIDEO.matcher(html).region(article, end);
    if (!video.find()) return null;
    String name = null;
    var names = G1_NAME.matcher(html).region(article, video.start());
    while (names.find()) name = names.group(1) != null ? names.group(1) : names.group(2);
    name = name == null ? null : HtmlUtils.htmlUnescape(name).strip();
    // Canal ao vivo, não um vídeo da matéria.
    if (name != null && name.toLowerCase(Locale.ROOT).startsWith("agora no g1")) return null;
    return new Video(
        "link",
        null,
        "https://globoplay.globo.com/v/" + video.group(1) + "/",
        name == null || name.isEmpty() ? null : shorten(name),
        null);
  }

  private static Map<String, String> meta(String html) {
    int end = html.toLowerCase(Locale.ROOT).indexOf("</head>");
    String head = html.substring(0, end > 0 ? end : Math.min(html.length(), 300_000));
    var found = new HashMap<String, String>();
    var tags = TAG_META.matcher(head);
    while (tags.find()) {
      var attributes = ArticleImages.attributes(tags.group());
      String key = attributes.getOrDefault("property", attributes.get("name"));
      String content = attributes.get("content");
      if (key != null && content != null)
        found.putIfAbsent(
            key.strip().toLowerCase(Locale.ROOT), HtmlUtils.htmlUnescape(content).strip());
    }
    return found;
  }

  /** VideoObject dos dados estruturados da página, na ordem em que aparecem. */
  private static List<JsonNode> declared(String html) {
    var videos = new ArrayList<JsonNode>();
    var scripts = LD_JSON.matcher(html);
    while (scripts.find()) {
      try {
        collect(JSON.readTree(scripts.group(1)), videos, 0);
      } catch (Exception e) {
        // Bloco malformado: segue para o próximo.
      }
    }
    return videos;
  }

  private static void collect(JsonNode node, List<JsonNode> videos, int depth) {
    if (depth > 12) return;
    if (node.isObject()) {
      var type = node.path("@type");
      boolean video = type.asText("").equals("VideoObject");
      for (var each : type) video |= each.asText("").equals("VideoObject");
      if (video) videos.add(node);
    }
    for (var child : node) collect(child, videos, depth + 1);
  }

  static String shorten(String title) {
    return title.length() <= 240 ? title : title.substring(0, 239).stripTrailing() + "…";
  }
}
