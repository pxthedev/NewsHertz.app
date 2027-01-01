package br.com.radar.ingestion;

import static org.assertj.core.api.Assertions.assertThat;

import org.junit.jupiter.api.Test;

class TechFeedsTest {
  @Test
  void readsTheEbcBodyFromDescriptionAndKeepsShortPreviewsOutOfTheReader() {
    var entry = new com.rometools.rome.feed.synd.SyndEntryImpl();
    var description = new com.rometools.rome.feed.synd.SyndContentImpl();
    entry.setDescription(description);
    description.setValue("<p>Uma sinopse.</p>");
    assertThat(IngestionService.agencyBrasilBody(entry)).isEmpty();
    String paragraph = "Texto de teste sobre tecnologia. ".repeat(5).trim();
    description.setValue(("<p>" + paragraph + "</p>").repeat(3));
    assertThat(IngestionService.agencyBrasilBody(entry))
        .isEqualTo(String.join("\n\n", paragraph, paragraph, paragraph));
    entry.setAuthor("Reuters");
    assertThat(IngestionService.agencyBrasilBody(entry)).isEmpty();
  }

  @Test
  void recognizesPortugueseAndEnglishTechInTitleOrDescription() {
    assertThat(TechFeeds.category("Inteligência artificial no Brasil", "", "tech-br"))
        .isEqualTo("ia");
    assertThat(TechFeeds.category("Security update", "Fixes two vulnerabilities", null))
        .isEqualTo("seguranca");
    assertThat(TechFeeds.category("Novos semicondutores anunciados", "", null)).isEqualTo("chips");
  }

  @Test
  void skipsUnrelatedStoriesFromMixedFeedsAndPromotionsFromAllFeeds() {
    assertThat(TechFeeds.category("Campeonato de futebol começa domingo", "", null)).isNull();
    assertThat(TechFeeds.category("Black Friday: descontos no iPhone", "", "gadgets")).isNull();
    assertThat(TechFeeds.category("Nova reportagem da editoria", "", "tech-br"))
        .isEqualTo("tech-br");
  }

  @Test
  void groupsDataCareersAnalyticsAndSpecialistFeeds() {
    assertThat(TechFeeds.category("O que faz um analista de dados?", "", null)).isEqualTo("dados");
    assertThat(TechFeeds.category("Python and SQL for reporting", "", null)).isEqualTo("dados");
    assertThat(TechFeeds.category("Google publica novidades", "", "dados")).isEqualTo("dados");
    assertThat(TechFeeds.category("Power BI sofre vazamento de dados", "", null))
        .isEqualTo("seguranca");
  }

  @Test
  void bankNewsGoesToBigTechsButCrimeAndServiceStoriesDoNot() {
    for (String title :
        java.util.List.of(
            "Nubank supera 130 milhões de clientes e lucra mais",
            "Itaú anuncia novo presidente para a América Latina",
            "JPMorgan vê risco de bolha em ações",
            "Goldman Sachs corta 3 mil vagas",
            "PIX bate novo recorde de transações em um dia",
            "Lucro do Banco do Brasil cai 20% no trimestre",
            "Maiores bancos dos EUA passam em teste de estresse",
            "Fintechs terão de seguir novas regras do Banco Central"))
      assertThat(TechFeeds.strictCategory(title, "bigtech")).as(title).isEqualTo("bigtech");
    for (String title :
        java.util.List.of(
            "Criminosos explodem agência do Bradesco no interior",
            "Mega-Sena: Caixa Econômica sorteia prêmio de R$ 50 milhões",
            "Homem é preso após roubo a agência do Itaú",
            "Golpe do Pix faz novas vítimas",
            "Bancos abrem no feriado? Veja o calendário do Santander",
            "Governo revisa meta de inflação para 2027",
            "Meta fiscal: governo anuncia cortes",
            "Inflação sobe 0,3% em dezembro"))
      assertThat(TechFeeds.strictCategory(title, "bigtech")).as(title).isNull();
  }

  @Test
  void foreignStoriesNeedAKnownCompanyAndSkipShoppingGuides() {
    assertThat(TechFeeds.foreignCategory("Tesla delivers its first robotaxis"))
        .isEqualTo("bigtech");
    assertThat(TechFeeds.foreignCategory("Nvidia unveils new GPU")).isEqualTo("chips");
    assertThat(TechFeeds.foreignCategory("Capital One to buy Cars.com for about $993 million"))
        .isEqualTo("bigtech");
    for (String title :
        java.util.List.of(
            "Stratospheric Airships Might Finally Be Ready for Prime Time",
            "The best Apple deals this week",
            "Best Samsung TVs of 2026",
            "Samsung promo codes: 30% off",
            "I Let OpenAI Loose on My iPhone",
            "How to turn off Gemini on your phone"))
      assertThat(TechFeeds.foreignCategory(title)).as(title).isNull();
  }

  @Test
  void blueskyOutletsBringOnlyLinksToTheirOwnSite() {
    var posted = java.time.Instant.parse("2026-12-01T12:00:00Z");
    java.util.function.Function<String, br.com.radar.rumors.BlueskyClient.Link> link =
        url ->
            new br.com.radar.rumors.BlueskyClient.Link(
                url, "Nvidia launches a GPU | VideoCardz.com", "About", posted);
    var entries =
        IngestionService.entries(
            java.util.List.of(
                link.apply("https://www.videocardz.com/newz/gpu"),
                link.apply("https://buff.ly/abc"),
                link.apply("https://evilvideocardz.com/x")),
            "videocardz.com");
    assertThat(entries).hasSize(1);
    assertThat(entries.getFirst().getTitle()).isEqualTo("Nvidia launches a GPU");
    assertThat(
            IngestionService.canonical(
                java.net.URI.create("https://www.engadget.com/1/a/?mrfcid=20261&utm_campaign=b")))
        .isEqualTo("https://www.engadget.com/1/a/");
    assertThat(entries.getFirst().getPublishedDate().toInstant()).isEqualTo(posted);
    assertThat(TechFeeds.catalog(false).stream().filter(TechFeeds.Feed::bluesky))
        .hasSize(6)
        .allMatch(TechFeeds.Feed::foreign);
  }

  @Test
  void tudoCelularUsesItsSectionsAndLeavesOffersOut() {
    java.util.function.BiFunction<String, java.util.List<String>, String> category =
        (title, labels) -> TechFeeds.tudoCelularCategory(title, "", labels);
    assertThat(category.apply("Moto G37 chega ao Brasil", java.util.List.of("Motorola")))
        .isEqualTo("gadgets");
    assertThat(category.apply("PS3: discos param de funcionar", java.util.List.of("Jogos", "Sony")))
        .isEqualTo("games");
    assertThat(
            category.apply(
                "Nova lei obriga operadoras a enviar alertas", java.util.List.of("Segurança")))
        .isEqualTo("tech-br");
    assertThat(category.apply("Veja a previsão do tempo", java.util.List.of("Curiosidade")))
        .isNull();
    for (String title :
        java.util.List.of(
            "Moto G37 em oferta: celular em até 15x na Amazon",
            "Memória turbinada: Galaxy A57 aparece no precinho na Amazon",
            "Copinha 2027: onde assistir aos jogos grátis e ao vivo na TV e internet",
            "Mega da Virada 2026: confira o horário do sorteio pela internet"))
      assertThat(category.apply(title, java.util.List.of("Samsung"))).as(title).isNull();
  }

  @Test
  void readsTheTudoCelularFeedWithoutItsPagesAndFixesTheTimeZone() throws Exception {
    String url = "https://www.tudocelular.com/feed/";
    String xml =
        """
        <rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel>
        <title>T</title><link>https://www.tudocelular.com</link><description>D</description>
        <item><title>Aplicação</title>
        <link>https://www.tudocelular.com/tech/noticias/n1/a.html</link>
        <pubDate>Fri, 01 Jan 2027 09:50:00 +0200</pubDate>
        <content:encoded><![CDATA[<a href="x"><img src="https://t2.tudocdn.net/849838?w=660" width="100%"/></a>]]></content:encoded>
        </item></channel></rss>""";
    byte[] bytes = xml.getBytes(java.nio.charset.StandardCharsets.UTF_8);
    var entry = RssFetcher.parse(RssFetcher.brazilianTime(url, bytes)).getFirst();
    assertThat(entry.getTitle()).isEqualTo("Aplicação");
    assertThat(entry.getPublishedDate().toInstant())
        .isEqualTo(java.time.Instant.parse("2027-01-01T12:50:00Z"));
    assertThat(RssFetcher.brazilianTime("https://g1.globo.com/rss/", bytes)).isSameAs(bytes);
    assertThat(ArticleImages.fromContent(entry, java.net.URI.create(entry.getLink())))
        .containsExactly("https://t2.tudocdn.net/849838?w=660");
    assertThat(br.com.radar.content.BrazilianPublishers.contains(entry.getLink())).isTrue();
    assertThat(
            br.com.radar.content.BrazilianPublishers.contains("https://tudocelular.com.evil.io/a"))
        .isFalse();
    assertThat(new RssFetcher("").pageText(entry.getLink())).isEmpty();
  }

  @Test
  void requiresOptInForLicensedPublishers() {
    assertThat(TechFeeds.catalog(false)).hasSize(22).noneMatch(TechFeeds.Feed::licensedOnly);
    assertThat(TechFeeds.catalog(true)).hasSize(27);
    assertThat(TechFeeds.catalog(false).stream().filter(TechFeeds.Feed::openFullText))
        .extracting(TechFeeds.Feed::id)
        .containsExactly("rss-wikimedia-tech");
  }
}
