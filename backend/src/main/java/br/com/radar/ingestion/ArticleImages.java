package br.com.radar.ingestion;

import com.rometools.rome.feed.synd.SyndEntry;
import java.net.URI;
import java.util.*;
import java.util.regex.Pattern;
import org.jdom2.Element;
import org.springframework.web.util.HtmlUtils;

/**
 * Acha a imagem de capa de uma matéria para a miniatura do feed e o topo do leitor.
 *
 * <p>Primeiro no próprio item do feed (media:content, media:thumbnail, enclosure ou a foto da
 * description, como fazem g1 e Agência Brasil); depois na página do veículo, pela og:image, a mesma
 * imagem que aparece na prévia de um link no WhatsApp. Cada foto é trocada pela versão leve que a
 * página oferece no srcset, quando há. A imagem não passa pelo servidor: o app a carrega direto do
 * veículo, tenta a segunda opção se a primeira falhar e, sem nenhuma, mostra o ícone da categoria.
 */
public final class ArticleImages {
  private ArticleImages() {}

  /**
   * Foto escolhida e uma segunda opção, diferente, para o app tentar se a primeira não carregar.
   */
  public record Cover(String url, String fallback) {
    public static final Cover NONE = new Cover(null, null);
  }

  private static final String MEDIA_RSS = "http://search.yahoo.com/mrss";
  private static final int MAX_LENGTH = 2048;
  private static final Pattern META = Pattern.compile("(?is)<meta\\b[^>]*>");
  private static final Pattern LINK = Pattern.compile("(?is)<link\\b[^>]*>");
  private static final Pattern IMG = Pattern.compile("(?is)<img\\b[^>]*>");
  private static final Pattern SRCSET_TAG =
      Pattern.compile("(?is)<(?:img|amp-img|source)\\b[^>]*>");
  private static final Pattern SRCSET_ENTRY =
      Pattern.compile("(?:^|,)\\s*(\\S+)\\s+(\\d{2,5})w(?=\\s*(?:,|$))");
  private static final Pattern ATTRIBUTE =
      Pattern.compile("(?is)([a-z][a-z0-9:_-]*)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'>]+))");

  /**
   * Largura da versão leve: nítida no topo do leitor em tela cheia e de sobra para a miniatura. O
   * g1 publica no feed e na og:image a foto original, de até 8 MB e 40 megapixels; JPEG progressivo
   * desse tamanho o celular nem consegue decodificar. A 984 px a mesma foto tem uns 90 KB.
   */
  private static final int LIGHT_WIDTH = 960;

  /** Abaixo disso a versão "leve" já perde nitidez no leitor. */
  private static final int MIN_LIGHT_WIDTH = 600;

  /** Sufixo de tamanho que o WordPress põe nas cópias: foto-1024x683.jpg, foto-scaled.jpg. */
  private static final Pattern SIZE_SUFFIX =
      Pattern.compile("-(\\d{2,5}x\\d{2,5}|scaled)(?=\\.[a-z0-9]{3,4}$)");

  /** Na ordem de preferência. */
  private static final List<String> META_KEYS =
      List.of(
          "og:image:secure_url", "og:image", "og:image:url", "twitter:image", "twitter:image:src");

  /** Logos, ícones e pixels de rastreio que os feeds e páginas misturam às fotos. */
  private static final Pattern NOT_A_PHOTO =
      Pattern.compile(
          "(?i)\\.(svg|gif|ico)$|(^|[/_.-])(logos?|icons?|favicon|avatar|placeholder|sprite|pixel"
              + "|blank|spacer|emoji)([/_.-]|$)");

  private static final Pattern TINY_STYLE =
      Pattern.compile("(?i)(^|[;\\s])(width|height)\\s*:\\s*[0-2](px)?\\s*(;|$)");

  /** Domínio sem esquema no começo do endereço, como "files.site.com.br/...". */
  private static final Pattern BARE_HOST =
      Pattern.compile("(?i)[a-z0-9-]+(\\.[a-z0-9-]+)*\\.[a-z]{2,}/");

  private static final Set<String> TRACKER_HOSTS =
      Set.of("gravatar.com", "feedburner.com", "doubleclick.net");

  /**
   * Imagens declaradas no próprio item do feed, válidas e sem repetição, na ordem de preferência.
   * {@code link} resolve endereços relativos.
   */
  public static List<String> fromEntry(SyndEntry entry, URI link) {
    var candidates = new ArrayList<String>();
    for (Element element : entry.getForeignMarkup()) media(element, candidates);
    for (var enclosure : entry.getEnclosures()) {
      String type = enclosure.getType();
      if (type == null || type.toLowerCase(Locale.ROOT).startsWith("image/"))
        candidates.add(enclosure.getUrl());
    }
    if (entry.getDescription() != null) images(entry.getDescription().getValue(), candidates);
    return valid(candidates, link);
  }

  /** Fotos do content:encoded, para veículos cuja página não pode ser lida. */
  static List<String> fromContent(SyndEntry entry, URI link) {
    var candidates = new ArrayList<String>();
    for (var content : entry.getContents()) images(content.getValue(), candidates);
    return valid(candidates, link);
  }

  /** og:image (e equivalentes) do HTML da página da matéria, na ordem de preferência. */
  public static List<String> fromPage(String html, URI page) {
    if (html == null || html.isEmpty()) return List.of();
    int end = html.toLowerCase(Locale.ROOT).indexOf("</head>");
    String head =
        end > 0 ? html.substring(0, end) : html.substring(0, Math.min(html.length(), 300_000));
    var found = new HashMap<String, String>();
    var meta = META.matcher(head);
    while (meta.find()) {
      var attributes = attributes(meta.group());
      String key = attributes.getOrDefault("property", attributes.get("name"));
      String content = attributes.get("content");
      if (key != null && content != null)
        found.putIfAbsent(key.strip().toLowerCase(Locale.ROOT), content);
    }
    var candidates = new ArrayList<String>();
    for (String key : META_KEYS) if (found.containsKey(key)) candidates.add(found.get(key));
    var links = LINK.matcher(head);
    while (links.find()) {
      var attributes = attributes(links.group());
      if ("image_src".equalsIgnoreCase(attributes.getOrDefault("rel", "").strip()))
        candidates.add(attributes.get("href"));
    }
    return valid(candidates, page);
  }

  /**
   * Versões leves das fotos da página, lidas do srcset das tags img, amp-img (g1) e source, por
   * {@link #photoKey}: de cada foto, a menor com pelo menos 960 px de largura ou, sem nenhuma
   * assim, a maior a partir de 600 px.
   */
  public static Map<String, String> lighterVersions(String html, URI page) {
    if (html == null || html.isEmpty()) return Map.of();
    var widths = new HashMap<String, Integer>();
    var urls = new HashMap<String, String>();
    var tags = SRCSET_TAG.matcher(html);
    while (tags.find()) {
      var attributes = attributes(tags.group());
      String srcset = attributes.getOrDefault("srcset", attributes.get("data-srcset"));
      if (srcset == null) continue;
      var entries = SRCSET_ENTRY.matcher(HtmlUtils.htmlUnescape(srcset).strip());
      while (entries.find()) {
        int width = Integer.parseInt(entries.group(2));
        if (width < MIN_LIGHT_WIDTH) continue;
        var url = normalize(entries.group(1), page);
        String key = url.map(ArticleImages::photoKey).orElse(null);
        if (key == null) continue;
        Integer current = widths.get(key);
        if (current == null || lighter(width, current)) {
          widths.put(key, width);
          urls.put(key, url.get());
        }
      }
    }
    return urls;
  }

  /**
   * Escolhe a capa entre as fotos do feed e as da página, nessa ordem. Cada foto entra precedida da
   * sua versão leve, quando a página a oferece; a segunda opção é a próxima foto diferente (em
   * geral o original da mesma foto).
   */
  public static Cover cover(List<String> feed, List<String> page, Map<String, String> lighter) {
    var ordered = new LinkedHashSet<String>();
    for (var images : List.of(feed, page)) {
      for (String image : images) {
        String key = photoKey(image);
        String light = key == null ? null : lighter.get(key);
        if (light != null) ordered.add(light);
        ordered.add(image);
      }
    }
    var iterator = ordered.iterator();
    if (!iterator.hasNext()) return Cover.NONE;
    String url = iterator.next();
    return new Cover(url, iterator.hasNext() ? iterator.next() : null);
  }

  /**
   * Identifica a mesma foto em tamanhos diferentes: a pasta e o nome do arquivo, sem o sufixo de
   * tamanho do WordPress. Serviços de recorte como o do g1 mantêm o caminho do original no fim do
   * endereço ({@code .../984x0/smart/.../TKeMki.../ap2631.jpg}).
   */
  static String photoKey(String url) {
    try {
      String path = URI.create(url).getPath();
      if (path == null) return null;
      String[] parts = path.toLowerCase(Locale.ROOT).split("/");
      if (parts.length < 2) return null;
      String folder = parts[parts.length - 2];
      String file = SIZE_SUFFIX.matcher(parts[parts.length - 1]).replaceFirst("");
      return folder.isEmpty() || file.length() < 5 ? null : folder + "/" + file;
    } catch (IllegalArgumentException e) {
      return null;
    }
  }

  /** Mais perto de 960 px por cima; sem nenhuma por cima, a maior. */
  private static boolean lighter(int width, int current) {
    if (width >= LIGHT_WIDTH) return current < LIGHT_WIDTH || width < current;
    return current < LIGHT_WIDTH && width > current;
  }

  /** Endereço HTTPS público, absoluto e com cara de foto; vazio se não servir. */
  static Optional<String> normalize(String raw, URI base) {
    if (raw == null) return Optional.empty();
    String value = HtmlUtils.htmlUnescape(raw).strip().replace(" ", "%20");
    if (value.isEmpty() || value.length() > MAX_LENGTH || value.startsWith("data:"))
      return Optional.empty();
    if (value.regionMatches(true, 0, "http://", 0, 7)) value = "https://" + value.substring(7);
    // Alguns feeds esquecem o esquema ("files.site.com/foto.jpg"); sem isso viraria caminho
    // relativo.
    if (BARE_HOST.matcher(value).lookingAt()) value = "https://" + value;
    try {
      URI uri = base == null ? URI.create(value) : base.resolve(value);
      String host = uri.getHost();
      if (!"https".equalsIgnoreCase(uri.getScheme())
          || host == null
          || !host.contains(".")
          || host.matches("[0-9.]+|.*:.*")
          || uri.getRawUserInfo() != null
          || (uri.getPort() != -1 && uri.getPort() != 443)) return Optional.empty();
      String lowerHost = host.toLowerCase(Locale.ROOT);
      for (String tracker : TRACKER_HOSTS)
        if (lowerHost.equals(tracker) || lowerHost.endsWith("." + tracker)) return Optional.empty();
      String path = Objects.requireNonNullElse(uri.getPath(), "").toLowerCase(Locale.ROOT);
      if (path.isEmpty() || path.equals("/") || NOT_A_PHOTO.matcher(path).find())
        return Optional.empty();
      String result = uri.toString();
      return result.length() > MAX_LENGTH ? Optional.empty() : Optional.of(result);
    } catch (IllegalArgumentException e) {
      return Optional.empty();
    }
  }

  private static List<String> valid(List<String> candidates, URI base) {
    var result = new LinkedHashSet<String>();
    for (String candidate : candidates) normalize(candidate, base).ifPresent(result::add);
    return List.copyOf(result);
  }

  /** media:content de imagem, media:thumbnail e o que estiver dentro de media:group. */
  private static void media(Element element, List<String> candidates) {
    if (element.getNamespaceURI() == null || !element.getNamespaceURI().startsWith(MEDIA_RSS))
      return;
    switch (element.getName()) {
      case "group" -> element.getChildren().forEach(child -> media(child, candidates));
      case "thumbnail" -> candidates.add(element.getAttributeValue("url"));
      case "content" -> {
        String medium = element.getAttributeValue("medium");
        String type = element.getAttributeValue("type");
        boolean image =
            medium != null
                ? medium.equalsIgnoreCase("image")
                : type == null || type.toLowerCase(Locale.ROOT).startsWith("image/");
        if (image) candidates.add(element.getAttributeValue("url"));
        element.getChildren().forEach(child -> media(child, candidates));
      }
      default -> {}
    }
  }

  private static void images(String html, List<String> candidates) {
    if (html == null) return;
    var tags = IMG.matcher(html);
    while (tags.find()) {
      var attributes = attributes(tags.group());
      String src = attributes.getOrDefault("src", attributes.get("data-src"));
      if (src != null && !tiny(attributes)) candidates.add(src);
    }
  }

  /** Pixel de rastreio: width/height de 1 ou 2 px no atributo ou no style. */
  private static boolean tiny(Map<String, String> attributes) {
    for (String side : List.of("width", "height"))
      if (attributes.getOrDefault(side, "").strip().matches("[0-2](px)?")) return true;
    return TINY_STYLE.matcher(attributes.getOrDefault("style", "")).find();
  }

  private static Map<String, String> attributes(String tag) {
    var result = new HashMap<String, String>();
    var matcher = ATTRIBUTE.matcher(tag);
    while (matcher.find()) {
      String value =
          matcher.group(2) != null
              ? matcher.group(2)
              : matcher.group(3) != null ? matcher.group(3) : matcher.group(4);
      result.putIfAbsent(matcher.group(1).toLowerCase(Locale.ROOT), value);
    }
    return result;
  }
}
