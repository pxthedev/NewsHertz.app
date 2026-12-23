package br.com.radar.content;

import br.com.radar.content.ContentModels.Entity;
import java.text.Normalizer;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Pattern;

/**
 * Empresas conhecidas que o app reconhece no título das matérias, para o filtro por empresa.
 *
 * <p>Os nomes diferenciam maiúsculas de minúsculas (sem acentos): "Meta" é a empresa, "meta" não.
 * As marcas contam para a dona ("ChatGPT" é OpenAI, "Instagram" é Meta), menos quando só dizem onde
 * algo aconteceu ("golpe no WhatsApp", "vídeo no TikTok").
 */
public final class Companies {
  /** Palavras que mostram que a marca é só o lugar do fato, não o assunto. */
  private static final String NOT_A_PLACE =
      "(?<!\\b(?:no|No|na|pelo|pela|via|nas|nos|on|On|por|de um|em) )";

  private record Company(String id, String name, Pattern pattern) {}

  private static Company company(String id, String name, String terms) {
    return new Company(id, name, Pattern.compile("\\b(?:" + terms + ")\\b"));
  }

  private static final List<Company> CATALOG =
      List.of(
          company("nvidia", "Nvidia", "Nvidia|NVIDIA|Jensen Huang"),
          company("apple", "Apple", "Apple|iPhones?|iPads?|MacBooks?|iOS|Tim Cook|John Ternus"),
          company(
              "google",
              "Google",
              "Google|Alphabet|Gemini|DeepMind|Waymo|Sundar Pichai|" + NOT_A_PLACE + "YouTube"),
          company(
              "microsoft",
              "Microsoft",
              "Microsoft|Windows \\d+|Copilot|Xbox|LinkedIn|Satya Nadella|GitHub"),
          // "Meta fiscal", "Meta de inflação" e afins são objetivos, não a empresa.
          company(
              "meta",
              "Meta",
              "Meta(?! (?:fiscal|climatica|anual|atuarial|central|global|inicial|de|da|do|das|dos"
                  + "|para|e)\\b)|Facebook|Zuckerberg|"
                  + NOT_A_PLACE
                  + "(?:Instagram|WhatsApp)"),
          company("amazon", "Amazon", "Amazon|AWS|Jeff Bezos|Andy Jassy"),
          company("openai", "OpenAI", "OpenAI|ChatGPT|Sam Altman"),
          company("anthropic", "Anthropic", "Anthropic|Claude (?:Code|Opus|Sonnet)|Dario Amodei"),
          company("tesla", "Tesla", "Tesla|Cybertruck"),
          company("spacex", "SpaceX", "SpaceX|Starlink|Starship"),
          company("xai", "xAI", "xAI|Grok"),
          company("tiktok", "TikTok", "ByteDance|" + NOT_A_PLACE + "TikTok"),
          company("samsung", "Samsung", "Samsung"),
          company("intel", "Intel", "Intel"),
          company("amd", "AMD", "AMD"),
          company("tsmc", "TSMC", "TSMC"),
          company("qualcomm", "Qualcomm", "Qualcomm"),
          company("asml", "ASML", "ASML"),
          company("ibm", "IBM", "IBM"),
          company("oracle", "Oracle", "Oracle|Larry Ellison"),
          company("salesforce", "Salesforce", "Salesforce|Slack"),
          company("netflix", "Netflix", "(?<!\\b(?:na|Na|on|On) )Netflix"),
          company("spotify", "Spotify", "(?<!\\b(?:no|No|on|On) )Spotify"),
          company("disney", "Disney", "Disney"),
          company("uber", "Uber", "(?<!\\b(?:de|do|da|por|um|no|na) )Uber"),
          company("airbnb", "Airbnb", "Airbnb"),
          company("sony", "Sony", "Sony|PlayStation"),
          company("nintendo", "Nintendo", "Nintendo"),
          company("huawei", "Huawei", "Huawei"),
          company("xiaomi", "Xiaomi", "Xiaomi"),
          company("alibaba", "Alibaba", "Alibaba"),
          company("tencent", "Tencent", "Tencent"),
          company("byd", "BYD", "BYD"),
          company("deepseek", "DeepSeek", "DeepSeek"),
          company("palantir", "Palantir", "Palantir"),
          company("cloudflare", "Cloudflare", "Cloudflare"),
          // Bancos, pagamentos e fintechs.
          company("jpmorgan", "JPMorgan", "J\\.?P\\.? ?Morgan(?: Chase)?|Jamie Dimon"),
          company("goldman-sachs", "Goldman Sachs", "Goldman(?: Sachs)?"),
          company("morgan-stanley", "Morgan Stanley", "Morgan Stanley"),
          company("bank-of-america", "Bank of America", "Bank of America|BofA"),
          company("citi", "Citi", "Citi(?:group|bank)?"),
          company("wells-fargo", "Wells Fargo", "Wells Fargo"),
          company("hsbc", "HSBC", "HSBC"),
          company("ubs", "UBS", "UBS"),
          company("barclays", "Barclays", "Barclays"),
          company("deutsche-bank", "Deutsche Bank", "Deutsche Bank"),
          company("bnp-paribas", "BNP Paribas", "BNP Paribas"),
          company("bbva", "BBVA", "BBVA"),
          company("santander", "Santander", "(?:Banco )?Santander"),
          company("capital-one", "Capital One", "Capital One"),
          company("revolut", "Revolut", "Revolut"),
          company("visa", "Visa", "Visa(?= (?:e|and|diz|lanca|anuncia|says|to|compra|fecha)\\b)"),
          company("mastercard", "Mastercard", "Master[cC]ard"),
          company("paypal", "PayPal", "PayPal"),
          company("stripe", "Stripe", "Stripe"),
          company("coinbase", "Coinbase", "Coinbase"),
          company("nubank", "Nubank", "Nubank|Nu Holdings"),
          company("itau", "Itaú", "Itau(?: Unibanco)?"),
          company("bradesco", "Bradesco", "Bradesco"),
          company("banco-do-brasil", "Banco do Brasil", "Banco do Brasil"),
          company("caixa", "Caixa", "Caixa Economica(?: Federal)?"),
          company("brb", "BRB", "BRB"),
          company("banco-master", "Banco Master", "Banco Master"),
          company("btg-pactual", "BTG Pactual", "BTG(?: Pactual)?"),
          company("banco-inter", "Banco Inter", "Banco Inter|Inter&Co"),
          company("c6-bank", "C6 Bank", "C6 Bank"),
          company("picpay", "PicPay", "PicPay"),
          company("mercado-pago", "Mercado Pago", "Mercado Pago"));

  /** Notícias do setor que não citam um banco pelo nome. */
  private static final Pattern BANKING =
      Pattern.compile(
          "\\b(?:fintechs?|bancos? digita(?:l|is)|open finance|pix|digital banks?|neobanks?"
              + "|(?:grandes|maiores|big|wall street|investment) (?:bancos|banks)"
              + "|bancos (?:americanos|europeus|brasileiros|privados|publicos|centrais"
              + "|de investimento)|setor bancario|sistema bancario|banking (?:sector|industry))\\b");

  /**
   * Ocorrências policiais, loterias e serviço ("abre no feriado?") citam empresas sem ser notícia
   * sobre elas.
   */
  private static final Pattern NOISE =
      Pattern.compile(
          "\\b(?:assalt\\w*|roub\\w*|furt\\w*|explod\\w*|explos\\w*|sequestr\\w*|homicidio"
              + "|assassin\\w*|preso|presa|presos|prende\\w*|motoristas?|incendio|golpes?|golpistas?"
              + "|agencia bancaria|loterias?|mega-sena|quina|lotofacil|concurso|feriado"
              + "|fgts|bolsa familia|abono salarial|calendario|saque|futebol|libertadores"
              + "|campeonato|copa|show|shows|arena|vagas de emprego)\\b");

  private Companies() {}

  /** Empresas citadas no texto, na ordem do catálogo. */
  public static List<Entity> in(String text) {
    String plain = plain(text);
    return CATALOG.stream()
        .filter(company -> company.pattern().matcher(plain).find())
        .map(company -> new Entity("company", company.id(), company.name()))
        .toList();
  }

  /**
   * Empresas de uma matéria: as do título ou, se ele não cita nenhuma ("Gigante dos chips lucra
   * mais"), as da primeira frase da sinopse.
   */
  public static List<Entity> of(String title, List<String> summary) {
    var found = in(title);
    if (!found.isEmpty() || summary == null || summary.isEmpty()) return found;
    return in(summary.getFirst().split("(?<=[.!?])\\s", 2)[0]);
  }

  /** O título é notícia de uma empresa conhecida ou do setor bancário? */
  public static boolean newsworthy(String title) {
    String plain = plain(title);
    String lower = plain.toLowerCase(java.util.Locale.ROOT);
    if (NOISE.matcher(lower).find()) return false;
    return BANKING.matcher(lower).find()
        || CATALOG.stream().anyMatch(company -> company.pattern().matcher(plain).find());
  }

  /** Junta as empresas achadas às entidades que a matéria já tem, sem repetir. */
  public static List<Entity> merge(List<Entity> current, List<Entity> found) {
    var merged = new ArrayList<>(current);
    for (var entity : found)
      if (merged.stream().noneMatch(e -> e.id().equals(entity.id()))) merged.add(entity);
    return List.copyOf(merged);
  }

  private static String plain(String value) {
    return Normalizer.normalize(value == null ? "" : value, Normalizer.Form.NFD)
        .replaceAll("\\p{M}+", "")
        .replace('\u2019', '\'');
  }
}
