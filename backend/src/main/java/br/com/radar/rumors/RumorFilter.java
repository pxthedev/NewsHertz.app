package br.com.radar.rumors;

import br.com.radar.ingestion.TechFeeds;
import java.text.Normalizer;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Decide se um post é um rumor de tecnologia: fala de tecnologia, traz sinal de informação ainda
 * não oficial (vazamento, "segundo fontes", "deve anunciar"...) e não é propaganda nem anúncio já
 * feito. Também extrai as palavras usadas para achar, depois, a matéria que confirma o rumor.
 */
public final class RumorFilter {
  /** Resultado da análise de um post. {@code category} é null quando o post não é rumor. */
  public record Verdict(String category, int confidence, List<String> signals) {
    public boolean accepted() {
      return category != null;
    }
  }

  /**
   * Palavras do post para comparar com as matérias; âncoras são nomes de marca, produto ou modelo.
   */
  public record Keys(List<String> keys, List<String> anchors) {}

  private record Signal(String name, Pattern pattern) {
    Signal(String name, String terms) {
      this(name, Pattern.compile("\\b(?:" + terms + ")\\b"));
    }
  }

  private static final List<Signal> SIGNALS =
      List.of(
          new Signal("vazamento", "leak(?:s|ed|er)?|vazou|vazad[oa]s?|vazamento[s]?|vaza"),
          new Signal("rumor", "rumou?r(?:s|ed)?|rumores|boato[s]?|especula(?:cao|coes|tion)"),
          new Signal(
              "fontes",
              "segundo fontes|fontes (?:dizem|afirmam|indicam|apontam|proximas)"
                  + "|de acordo com fontes|according to (?:sources|people familiar|a report)"
                  + "|sources (?:say|said|tell|told|claim|familiar)|people familiar"
                  + "|reportedly|report(?:s)? (?:say|claim|suggest)|insiders?|exclusiv[oae]|scoop"
                  + "|furo|supply chain|cadeia de (?:suprimentos|fornecedores)"),
          new Signal(
              "lancamento-futuro",
              "deve(?:m|ra|rao)? (?:anunciar|lancar|chegar|estrear|apresentar|ganhar)"
                  + "|vai (?:anunciar|lancar|apresentar)|vao (?:anunciar|lancar|apresentar)"
                  + "|(?:is|are) (?:set|expected|planning|preparing|gearing up|poised) to"
                  + "|will (?:announce|launch|unveil|release|debut|ship)"
                  + "|plans? to (?:announce|launch|release|unveil)|upcoming|in the works"
                  + "|coming (?:soon|next|later)|em breve|em desenvolvimento|testando internamente"),
          new Signal(
              "evidencia",
              "codename|code name|codinome|prototyp(?:e|es)|prototipo[s]?|internal (?:memo|documents?|build)"
                  + "|documentos? internos?|memorando interno|renders?|dummy units?|cad files?"
                  + "|geekbench|fcc filing|certificacao|homologad[oa] pela anatel|firmware|beta code"
                  + "|apk teardown|strings? (?:in|no) (?:the )?(?:code|codigo)"));

  /** Anúncio já oficial ou cobertura de algo que já aconteceu: não é rumor. */
  private static final Pattern OFFICIAL =
      Pattern.compile(
          "\\b(?:it['’]?s official|officially (?:announced|launched|confirmed|unveiled)|announced today"
              + "|just (?:announced|launched|released)|now available|available now"
              + "|ja (?:esta )?disponivel|anunciou oficialmente|lancou oficialmente"
              + "|confirmou oficialmente|acaba de (?:anunciar|lancar)|press release)\\b");

  /** Promoção, sorteio e oferta. */
  private static final Pattern PROMO =
      Pattern.compile(
          "\\b(?:giveaway|sorteio|sorteando|promo(?:cao|tion)?|desconto[s]?|discount"
              + "|coupon|cupom|cupons|on sale|oferta[s]?|black friday|cyber monday|patrocinado"
              + "|sponsored|ad|publi|link na bio|use o codigo|use code)\\b");

  private static final Pattern URL = Pattern.compile("https?://\\S+");
  private static final Pattern MENTION = Pattern.compile("@\\w+");
  private static final Pattern MODEL = Pattern.compile("^(?=.*[a-z])(?=.*\\d)[a-z0-9]{2,20}$");

  private static final Set<String> STOPWORDS =
      words(
          // português
          "a",
          "o",
          "as",
          "os",
          "um",
          "uma",
          "uns",
          "umas",
          "de",
          "do",
          "da",
          "dos",
          "das",
          "em",
          "no",
          "na",
          "nos",
          "nas",
          "por",
          "para",
          "pra",
          "com",
          "sem",
          "sob",
          "sobre",
          "e",
          "ou",
          "que",
          "se",
          "ao",
          "aos",
          "mais",
          "menos",
          "muito",
          "muita",
          "ja",
          "nao",
          "sim",
          "ser",
          "sera",
          "foi",
          "vai",
          "vao",
          "deve",
          "devem",
          "pode",
          "podem",
          "esta",
          "este",
          "isso",
          "isto",
          "essa",
          "esse",
          "como",
          "quando",
          "onde",
          "seu",
          "sua",
          "seus",
          "suas",
          "ele",
          "ela",
          "eles",
          "elas",
          "tem",
          "ter",
          "ano",
          "anos",
          "novo",
          "nova",
          "novos",
          "novas",
          "ainda",
          "tambem",
          "entre",
          "ate",
          "apos",
          "segundo",
          "fontes",
          "rumor",
          "rumores",
          "vazamento",
          "vazou",
          "lancar",
          "anunciar",
          "lancamento",
          "hoje",
          "amanha",
          "via",
          // inglês
          "the",
          "an",
          "of",
          "to",
          "in",
          "on",
          "at",
          "for",
          "with",
          "and",
          "or",
          "is",
          "are",
          "was",
          "were",
          "be",
          "been",
          "will",
          "would",
          "could",
          "should",
          "may",
          "might",
          "this",
          "that",
          "these",
          "those",
          "it",
          "its",
          "from",
          "by",
          "as",
          "about",
          "into",
          "than",
          "then",
          "new",
          "next",
          "year",
          "just",
          "more",
          "also",
          "has",
          "have",
          "had",
          "not",
          "but",
          "so",
          "if",
          "per",
          "sources",
          "source",
          "reportedly",
          "report",
          "leak",
          "leaked",
          "leaks",
          "launch",
          "announce",
          "upcoming",
          "expected",
          "set",
          "plans",
          "according",
          "people",
          "familiar",
          "says",
          "said",
          "say",
          "rt",
          "via",
          "amp",
          "today",
          "tomorrow",
          "soon",
          "i",
          "we",
          "you",
          "they",
          "my",
          "our",
          "your",
          "their",
          "what",
          "which",
          "who",
          "can",
          "get",
          "like",
          "now",
          "one",
          "all",
          "some",
          "any",
          "out",
          "up",
          "over",
          "here",
          "there");

  /** Marcas e produtos que contam como âncora mesmo no começo da frase. */
  private static final Set<String> BRANDS =
      Set.of(
          "apple",
          "iphone",
          "ipad",
          "macbook",
          "imac",
          "airpods",
          "vision",
          "ios",
          "macos",
          "samsung",
          "galaxy",
          "google",
          "pixel",
          "android",
          "microsoft",
          "windows",
          "xbox",
          "surface",
          "copilot",
          "sony",
          "playstation",
          "ps5",
          "ps6",
          "nintendo",
          "switch",
          "openai",
          "chatgpt",
          "gpt",
          "sora",
          "anthropic",
          "claude",
          "gemini",
          "meta",
          "quest",
          "llama",
          "nvidia",
          "rtx",
          "geforce",
          "amd",
          "ryzen",
          "radeon",
          "intel",
          "qualcomm",
          "snapdragon",
          "tesla",
          "spacex",
          "starship",
          "starlink",
          "xiaomi",
          "motorola",
          "huawei",
          "oneplus",
          "tiktok",
          "whatsapp",
          "instagram",
          "youtube",
          "netflix",
          "spotify",
          "amazon",
          "alexa",
          "kindle",
          "deepseek",
          "valve",
          "steam",
          "garmin",
          "tsmc",
          "grok",
          "xai",
          "neuralink");

  private RumorFilter() {}

  private static Set<String> words(String... values) {
    return Set.copyOf(java.util.Arrays.asList(values));
  }

  /**
   * Analisa um post. {@code watched} marca contas da lista de vazadores conhecidos: delas basta o
   * post falar de tecnologia; das demais é preciso um sinal de rumor e engajamento mínimo.
   */
  public static Verdict classify(String text, boolean watched, long likes, long minLikes) {
    if (text == null || text.isBlank()) return reject();
    String raw = MENTION.matcher(URL.matcher(text).replaceAll(" ")).replaceAll(" ");
    String folded = fold(raw);
    if (OFFICIAL.matcher(folded).find() || PROMO.matcher(folded).find()) return reject();
    String category = TechFeeds.strictCategory(raw.replace('#', ' '), null);
    if (category == null) return reject();
    var signals = new ArrayList<String>();
    for (Signal signal : SIGNALS)
      if (signal.pattern().matcher(folded).find()) signals.add(signal.name());
    if (!watched && (signals.isEmpty() || likes < minLikes)) return reject();
    int confidence = watched ? 45 : 20;
    confidence += Math.min(30, signals.size() * 12);
    if (likes > 0) confidence += (int) Math.min(20, Math.round(Math.log10(likes + 1) * 5));
    return new Verdict(category, Math.min(100, confidence), List.copyOf(signals));
  }

  /** O texto fala de vazamento, rumor ou fontes: repete o rumor, não confirma. */
  static boolean unconfirmed(String text) {
    String folded = fold(text);
    return SIGNALS.stream()
        .filter(s -> Set.of("vazamento", "rumor", "fontes").contains(s.name()))
        .anyMatch(s -> s.pattern().matcher(folded).find());
  }

  private static Verdict reject() {
    return new Verdict(null, 0, List.of());
  }

  /**
   * Palavras relevantes do texto, já sem acento e em minúsculas. Junta "iPhone 18" e "GPT-6" num
   * token só ("iphone18", "gpt6"), igual nos dois lados, para casar modelos e versões.
   */
  public static Keys keys(String text) {
    if (text == null) return new Keys(List.of(), List.of());
    String raw = MENTION.matcher(URL.matcher(text).replaceAll(" ")).replaceAll(" ");
    var keys = new LinkedHashSet<String>();
    var anchors = new LinkedHashSet<String>();
    String[] words = raw.split("[^\\p{L}\\p{N}]+");
    String previous = null;
    boolean sentenceStart = true;
    for (int i = 0; i < words.length; i++) {
      String original = words[i];
      if (original.isEmpty()) continue;
      String word = fold(original);
      boolean stop = STOPWORDS.contains(word);
      if (!stop && (word.length() >= 3 || MODEL.matcher(word).matches())) {
        keys.add(word);
        if (MODEL.matcher(word).matches() || BRANDS.contains(word)) anchors.add(word);
        else if (!sentenceStart && hasUpper(original)) anchors.add(word);
        else if (hasInnerUpper(original)) anchors.add(word); // iPhone, macOS, OpenAI
      }
      // Marca seguida de número: "iPhone 18" -> "iphone18"; "Galaxy S26" já vem junto.
      if (previous != null && word.matches("\\d{1,4}") && !word.matches("(19|20)\\d\\d")) {
        String joined = previous + word;
        keys.add(joined);
        anchors.add(joined);
      }
      previous = !stop && word.matches("[a-z]{2,15}") ? word : null;
      sentenceStart = false;
    }
    // Pontuação de fim de frase seguida de maiúscula não conta como nome próprio.
    for (Matcher m = Pattern.compile("[.!?]\\s+(\\p{Lu}\\p{Ll}+)").matcher(raw); m.find(); ) {
      String w = fold(m.group(1));
      if (!hasInnerUpper(m.group(1)) && !BRANDS.contains(w)) anchors.remove(w);
    }
    return new Keys(limit(keys, 30), limit(anchors, 15));
  }

  /** Tokens de uma matéria, no mesmo formato de {@link #keys}. */
  public static Set<String> tokens(String text) {
    var tokens = new LinkedHashSet<String>();
    if (text == null) return tokens;
    String previous = null;
    for (String original : text.split("[^\\p{L}\\p{N}]+")) {
      if (original.isEmpty()) continue;
      String word = fold(original);
      tokens.add(word);
      if (previous != null && word.matches("\\d{1,4}") && !word.matches("(19|20)\\d\\d"))
        tokens.add(previous + word);
      previous = !STOPWORDS.contains(word) && word.matches("[a-z]{2,15}") ? word : null;
    }
    return tokens;
  }

  private static boolean hasUpper(String s) {
    return !s.isEmpty() && Character.isUpperCase(s.codePointAt(0));
  }

  private static boolean hasInnerUpper(String s) {
    for (int i = 1; i < s.length(); i++) if (Character.isUpperCase(s.charAt(i))) return true;
    return false;
  }

  private static List<String> limit(Set<String> values, int max) {
    return values.stream().limit(max).toList();
  }

  static String fold(String value) {
    return Normalizer.normalize(value, Normalizer.Form.NFD)
        .replaceAll("\\p{M}+", "")
        .toLowerCase(Locale.ROOT);
  }
}
