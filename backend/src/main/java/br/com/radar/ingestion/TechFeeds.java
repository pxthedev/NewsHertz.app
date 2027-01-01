package br.com.radar.ingestion;

import br.com.radar.content.Companies;
import br.com.radar.content.ForeignPublishers;
import java.net.URI;
import java.text.Normalizer;
import java.util.List;
import java.util.Locale;
import java.util.regex.Pattern;

public final class TechFeeds {
  record Feed(
      String id,
      String name,
      String url,
      String fallback,
      boolean licensedOnly,
      boolean openFullText) {
    Feed(String id, String name, String url, String fallback, boolean licensedOnly) {
      this(id, name, url, fallback, licensedOnly, false);
    }

    /** Veículo de fora do Brasil: entra só com título e sinopse em português. */
    boolean foreign() {
      return ForeignPublishers.contains(url);
    }

    /**
     * Veículo lido pelos posts dele no Bluesky, em vez de RSS. O nome de usuário lá é o próprio
     * domínio do site, o que garante que a conta é do veículo.
     */
    boolean bluesky() {
      return id.startsWith("bsky-");
    }

    /** Editoria geral de economia: a matéria só entra se o título falar de tecnologia ou bancos. */
    boolean titleOnly() {
      return id.endsWith("-economia");
    }

    /** As páginas pedem verificação contra robôs: texto e foto vêm só do feed oficial. */
    boolean feedOnly() {
      return id.equals(TUDOCELULAR);
    }

    String host() {
      return URI.create(url).getHost();
    }
  }

  private static final String TUDOCELULAR = "rss-tudocelular";

  private static final List<Feed> CATALOG =
      List.of(
          new Feed(
              "rss-g1-tech", "g1", "https://g1.globo.com/rss/g1/tecnologia/", "tech-br", false),
          new Feed(
              "rss-cnn-brasil", "CNN Brasil", "https://admin.cnnbrasil.com.br/feed/", null, false),
          new Feed(
              "rss-ebc-geral",
              "Agência Brasil (EBC)",
              "https://agenciabrasil.ebc.com.br/rss/geral/feed.xml",
              null,
              false),
          new Feed("rss-g1-economia", "g1", "https://g1.globo.com/rss/g1/economia/", null, false),
          new Feed(
              "rss-ebc-economia",
              "Agência Brasil (EBC)",
              "https://agenciabrasil.ebc.com.br/rss/economia/feed.xml",
              null,
              false),
          new Feed("rss-canaltech", "Canaltech", "https://canaltech.com.br/rss/", null, false),
          new Feed("rss-tecnoblog", "Tecnoblog", "https://tecnoblog.net/feed/", "tech-br", false),
          new Feed(TUDOCELULAR, "TudoCelular", "https://www.tudocelular.com/feed/", null, false),
          new Feed(
              "rss-techcrunch", "TechCrunch", "https://techcrunch.com/feed/", "startups", false),
          new Feed(
              "rss-ars",
              "Ars Technica",
              "https://feeds.arstechnica.com/arstechnica/index",
              null,
              false),
          new Feed("rss-wired", "WIRED", "https://www.wired.com/feed/rss", null, false),
          new Feed("rss-verge", "The Verge", "https://www.theverge.com/rss/index.xml", null, false),
          new Feed(
              "rss-mit-tr",
              "MIT Technology Review",
              "https://www.technologyreview.com/feed/",
              null,
              false),
          new Feed("rss-dbt", "dbt Labs", "https://www.getdbt.com/blog/feed.xml", "dados", false),
          new Feed(
              "rss-wikimedia-tech",
              "Wikimedia Diff",
              "https://diff.wikimedia.org/category/technology/feed/",
              "programacao",
              false,
              true),
          new Feed(
              "rss-power-bi",
              "Microsoft Power BI",
              "https://community.fabric.microsoft.com/t5/s/rss/board?board.id=fbc_pbiupdatesblog",
              "dados",
              false),
          new Feed(
              "rss-bbc-tech",
              "BBC News",
              "https://feeds.bbci.co.uk/news/technology/rss.xml",
              "bigtech",
              true),
          new Feed(
              "rss-guardian-tech",
              "The Guardian",
              "https://www.theguardian.com/uk/technology/rss",
              "bigtech",
              true),
          new Feed(
              "rss-nyt-tech",
              "The New York Times",
              "https://rss.nytimes.com/services/xml/rss/nyt/Technology.xml",
              "bigtech",
              true),
          new Feed(
              "rss-cnbc-tech",
              "CNBC",
              "https://www.cnbc.com/id/19854910/device/rss/rss.html",
              "bigtech",
              true),
          new Feed(
              "rss-cnbc-finance",
              "CNBC",
              "https://www.cnbc.com/id/10000664/device/rss/rss.html",
              "bigtech",
              true),
          bluesky("9to5mac", "9to5Mac", "9to5mac.com"),
          bluesky("9to5google", "9to5Google", "9to5google.com"),
          bluesky("bleeping", "BleepingComputer", "bleepingcomputer.com"),
          bluesky("videocardz", "VideoCardz", "videocardz.com"),
          bluesky("404media", "404 Media", "404media.co"),
          bluesky("engadget", "Engadget", "engadget.com"));

  private static Feed bluesky(String id, String name, String domain) {
    return new Feed("bsky-" + id, name, "https://" + domain + "/", null, false);
  }

  /**
   * Matéria de um dos veículos lidos pelo Bluesky. Eles também publicam vazamentos, então nem toda
   * matéria deles confirma um rumor.
   */
  public static boolean fromBlueskyOutlet(String url) {
    try {
      String host = URI.create(url).getHost();
      return host != null
          && CATALOG.stream()
              .anyMatch(
                  f -> f.bluesky() && (host.equals(f.host()) || host.endsWith("." + f.host())));
    } catch (IllegalArgumentException e) {
      return false;
    }
  }

  private record Rule(String category, Pattern pattern) {
    Rule(String category, String terms) {
      this(category, Pattern.compile("\\b(?:" + terms + ")\\b"));
    }
  }

  private static final List<Rule> RULES =
      List.of(
          new Rule(
              "seguranca",
              "cybersecurity|ransomware|malware|phishing|data breach|vulnerabilit(?:y|ies)|vulnerabilidade[s]?|vazamento de dados|ciberseguranca|ataque hacker|ataques hackers|hacker[s]?|spyware|criptografia|golpe[s]? digita(?:l|is)|golpe[s]? (?:online|virtual|virtuais|pela internet|no whatsapp|via whatsapp)"),
          new Rule(
              "ia",
              "llm[s]?|chatgpt|openai|anthropic|claude|gemini|artificial intelligence|inteligencia artificial|machine learning"),
          new Rule(
              "chips",
              "chip[s]?|chipset[s]?|semiconductor[s]?|semicondutor(?:es)?|gpu[s]?|cpu[s]?|processador(?:es)?|nvidia|tsmc|qualcomm|computacao quantica|computador(?:es)? quantico[s]?|tecnologia quantica|pos-quantica|huawei"),
          new Rule(
              "regulacao",
              "antitrust|antitruste|lgpd|data protection|digital markets act|regulacao digital|regulamentacao de ia"),
          new Rule(
              "espaco",
              "spacex|nasa|starship|foguete[s]?|satellite[s]?|satelite[s]?|estacao espacial|astronauta[s]?|missao espacial|agencia espacial|telescopio[s]?|asteroide[s]?"),
          new Rule("cripto", "bitcoin|crypto|criptomoeda[s]?|ethereum|blockchain"),
          new Rule(
              "games",
              "gaming|games?|video games?|videogame[s]?|jogos eletronicos|esports?|e-sports?|playstation|xbox|nintendo|steam deck"),
          new Rule(
              "dados",
              "sql|power bi|tableau|bigquery|snowflake|analista(?:s)? de dados|analise de dados|analitica de dados|engenharia de dados|ciencia de dados|visualizacao de dados|data analyst[s]?|data engineering|data analytics|data science|data visualization|data warehouse[s]?|business intelligence"),
          new Rule(
              "programacao",
              "programacao|programming|github|javascript|python|open source|codigo aberto|software development|developer tools|kubernetes"),
          new Rule(
              "gadgets",
              "smartphone[s]?|iphone[s]?|android|pixel|galaxy|laptop[s]?|notebook[s]?|smartwatch|wearables|tablet[s]?"),
          new Rule("startups", "startup[s]?|venture capital|seed funding|rodada de investimento"),
          new Rule(
              "bigtech",
              "apple|google|microsoft|meta|amazon web services|tiktok|instagram|whatsapp|youtube|big techs?|software|social media|redes sociais|cloud computing|computacao em nuvem"));

  private static final Pattern PROMOTION =
      Pattern.compile(
          "\\b(?:sponsored content|partner content|conteudo patrocinado|publicidade|publieditorial|black friday|cyber monday)\\b");

  /**
   * Guias de compra, cupons, listas e relatos em primeira pessoa: citam marcas, mas não são
   * notícia.
   */
  private static final Pattern SHOPPING =
      Pattern.compile(
          "^i [a-z]|^(?:the )?\\d* ?best\\b|\\b(?:deals?|coupons?|promo codes?|discounts?|gift guide|how to"
              + "|hands-on|review)\\b|\\d+% off|\\$\\d+ off|\\bpromo code");

  /** Ofertas, loterias e guias de transmissão que o TudoCelular publica junto com as notícias. */
  private static final Pattern NOT_NEWS =
      Pattern.compile(
          "\\b(?:em oferta|ofertas?|promoc(?:ao|oes)|precinho|descontos?|cup(?:om|ons)|menor preco"
              + "|em ate \\d+x|onde assistir|mega da virada|mega-sena|loterias?|retrospectiva"
              + "|noticias mais lidas)\\b");

  private static final Pattern PHONES =
      Pattern.compile("\\b(?:celular(?:es)?|operadoras?|aplicativos?|apps?|internet)\\b");

  /** Seções do TudoCelular que também trazem assuntos fora de tecnologia. */
  private static final List<String> MIXED_SECTIONS =
      List.of("curiosidade", "economia e mercado", "seguranca");

  /**
   * Categoria de uma matéria do TudoCelular. Muitos títulos só trazem o modelo do aparelho ("Moto
   * G37"), então a seção e a marca informadas no feed completam as regras de texto.
   */
  static String tudoCelularCategory(String title, String excerpt, List<String> labels) {
    String text = normalize(title);
    if (NOT_NEWS.matcher(text).find()) return null;
    String category = category(title, excerpt, null);
    if (category != null || PROMOTION.matcher(text).find()) return category;
    var sections = labels.stream().map(TechFeeds::normalize).toList();
    if (sections.contains("jogos")) return "games";
    if (sections.stream().anyMatch(label -> !MIXED_SECTIONS.contains(label))) return "gadgets";
    return PHONES.matcher(text).find() ? "tech-br" : null;
  }

  private TechFeeds() {}

  /**
   * Categoria de uma matéria de veículo de fora: só entra se o título (em inglês) for notícia de
   * uma empresa conhecida ou de bancos.
   */
  static String foreignCategory(String title) {
    if (!Companies.newsworthy(title) || SHOPPING.matcher(normalize(title)).find()) return null;
    return category(title, "", "bigtech");
  }

  static List<Feed> catalog(boolean licensed) {
    return CATALOG.stream().filter(feed -> licensed || !feed.licensedOnly()).toList();
  }

  static String category(String title, String excerpt, String fallback) {
    String normalizedTitle = normalize(title);
    if (PROMOTION.matcher(normalizedTitle).find()) return null;
    if ("dados".equals(fallback)) return fallback;
    for (String raw : List.of(title, excerpt)) {
      String text = normalize(raw);
      // A sigla só vale em maiúsculas: "ia" também é o verbo ir ("ele ia para casa").
      boolean acronym = UPPERCASE_AI.matcher(raw).find();
      for (Rule rule : RULES) {
        if (rule.pattern().matcher(text).find() || (acronym && rule.category().equals("ia")))
          return rule.category();
      }
    }
    return fallback;
  }

  /** Tópico de uma matéria de tecnologia que cita IA, mas não é sobre IA. */
  static String withoutAi(String title) {
    String text = normalize(title);
    for (Rule rule : RULES)
      if (!rule.category().equals("ia") && rule.pattern().matcher(text).find())
        return rule.category();
    return "bigtech";
  }

  private static final Pattern UPPERCASE_AI = Pattern.compile("\\b(?:IAs?|AIs?)\\b");

  /**
   * Regras da checagem estrita do Google News, aplicadas só ao título. Mais exigentes que RULES:
   * ficam de fora palavras que em português têm outro sentido ("ia" do verbo ir, "programação" de
   * evento, "meta" de objetivo) e termos que aparecem em qualquer notícia ("redes sociais"). IA em
   * maiúsculas é tratada à parte, antes de baixar a caixa.
   */
  private static final List<Rule> STRICT =
      List.of(
          new Rule(
              "seguranca",
              "cybersecurity|ransomware|malware|phishing|data breach|vulnerabilit(?:y|ies)"
                  + "|vulnerabilidade[s]?|vazamento de dados|ciberseguranca|ciberataque[s]?"
                  + "|ataque[s]? hacker[s]?|hacker[s]?|spyware|criptografia|golpe[s]? digita(?:l|is)"
                  + "|golpe[s]? (?:online|virtual|virtuais|pela internet|no whatsapp|via whatsapp)"),
          new Rule(
              "ia",
              "llm[s]?|chatgpt|openai|anthropic|gemini|copilot|midjourney|deepseek|deepfake[s]?"
                  + "|artificial intelligence|inteligencia[s]? artificia(?:l|is)|machine learning"
                  + "|aprendizado de maquina"),
          new Rule(
              "chips",
              "chip[s]?|chipset[s]?|semiconductor[s]?|semicondutor(?:es)?|gpu[s]?|cpu[s]?"
                  + "|processador(?:es)?|nvidia|tsmc|qualcomm|intel|amd|computacao quantica"
                  + "|computador(?:es)? quantico[s]?|tecnologia quantica|pos-quantica|huawei"),
          new Rule(
              "regulacao",
              "antitrust|antitruste|lgpd|anpd|data protection|digital markets act|regulacao digital"
                  + "|regulamentacao da ia|regulacao da ia|marco civil da internet"
                  + "|(?:regulacao|regulamentacao|pl) das big techs|pl das fake news"),
          new Rule(
              "espaco",
              "spacex|nasa|starship|foguete[s]?|satellite[s]?|satelite[s]?|estacao espacial"
                  + "|astronauta[s]?|missao espacial|agencia espacial|telescopio[s]?|asteroide[s]?"),
          new Rule("cripto", "bitcoin|crypto|criptomoeda[s]?|criptoativo[s]?|ethereum|blockchain"),
          new Rule(
              "games",
              "gaming|games?|video games?|videogame[s]?|jogos eletronicos|esports?|e-sports?"
                  + "|playstation|xbox|nintendo|steam|gta"),
          new Rule(
              "dados",
              "sql|power bi|bigquery|snowflake|analista(?:s)? de dados|analise de dados"
                  + "|engenharia de dados|ciencia de dados|data analytics|data science"
                  + "|business intelligence"),
          new Rule(
              "programacao",
              "linguagem de programacao|programador(?:es|a|as)?|desenvolvedor(?:es|a|as)? de software"
                  + "|programming|github|javascript|typescript|python|open source|codigo aberto"
                  + "|kubernetes"),
          new Rule(
              "gadgets",
              "smartphone[s]?|iphone[s]?|android|pixel|galaxy|laptop[s]?|notebook[s]?|smartwatch"
                  + "|wearables|tablet[s]?|ipad|macbook"),
          new Rule("startups", "startup[s]?|venture capital|unicornio[s]?|rodada de investimento"),
          new Rule(
              "bigtech",
              "apple|google|microsoft|meta platforms|zuckerberg|amazon|aws|tiktok|bytedance"
                  + "|instagram|whatsapp|youtube|big techs?|samsung|netflix|spotify|elon musk"),
          new Rule(
              "tech-br",
              "tecnologia[s]?|tecnologic[ao]s?|inovacao tecnologica|anatel|5g"
                  + "|telecomunicac(?:ao|oes)|ministerio da ciencia|robo[s]?|robotica"
                  + "|data centers?|software[s]?|computacao em nuvem|cloud computing"));

  private static final Pattern UPPERCASE_IA = Pattern.compile("\\bIAs?\\b");

  /**
   * Categoria do título pelas regras estritas, sem cair no tópico padrão: null quando o título não
   * fala de tecnologia. Se o tópico preferido também bater, ele vence.
   */
  public static String strictCategory(String title, String preferred) {
    String raw = title == null ? "" : title;
    String normalized = normalize(raw);
    if (PROMOTION.matcher(normalized).find()) return null;
    String first = UPPERCASE_IA.matcher(raw).find() ? "ia" : null;
    if ("ia".equals(first) && "ia".equals(preferred)) return preferred;
    boolean company = Companies.newsworthy(raw);
    if (company && "bigtech".equals(preferred)) return preferred;
    for (Rule rule : STRICT) {
      if (!rule.pattern().matcher(normalized).find()) continue;
      if (rule.category().equals(preferred)) return preferred;
      if (first == null) first = rule.category();
    }
    return first == null && company ? "bigtech" : first;
  }

  private static String normalize(String value) {
    return Normalizer.normalize(value, Normalizer.Form.NFD)
        .replaceAll("\\p{M}+", "")
        .toLowerCase(Locale.ROOT);
  }
}
