package br.com.radar.content;

import static org.assertj.core.api.Assertions.assertThat;

import br.com.radar.content.ContentModels.Entity;
import java.util.List;
import java.util.stream.Stream;
import org.junit.jupiter.api.Test;

class CompaniesTest {
  private static List<String> names(String title) {
    return Companies.in(title).stream().map(Entity::name).toList();
  }

  @Test
  void findsCompaniesByNameProductAndPeopleInBothLanguages() {
    assertThat(names("Dona do ChatGPT fecha acordo com a Microsoft"))
        .containsExactlyInAnyOrder("OpenAI", "Microsoft");
    assertThat(names("Zuckerberg defende novo recurso do WhatsApp")).containsExactly("Meta");
    assertThat(names("Meta lança óculos inteligentes")).containsExactly("Meta");
    assertThat(names("J.P. Morgan e Itaú disputam cliente")).containsExactly("JPMorgan", "Itaú");
    assertThat(names("Apple’s new iPhone is here")).containsExactly("Apple");
  }

  @Test
  void ignoresCommonWordsAndPlacesWhereSomethingHappened() {
    for (String title :
        List.of(
            "Meta fiscal de 2027 é aprovada",
            "Meta de inflação sobe",
            "Governo cumpre a meta do ano",
            "Golpe no WhatsApp faz novas vítimas",
            "Vídeo viraliza no TikTok",
            "Vídeo publicado pelo Instagram mostra acidente",
            "Desmatamento na Amazônia cai",
            "Motorista de Uber devolve carteira",
            "H-1B Visa rules change")) assertThat(names(title)).as(title).isEmpty();
  }

  @Test
  void usesTheFirstSentenceOfTheSynopsisOnlyWhenTheTitleNamesNoCompany() {
    var synopsis = List.of("A Nvidia lucrou mais no trimestre. A Intel perdeu espaço.");
    assertThat(Companies.of("Gigante dos chips lucra mais", synopsis))
        .extracting(Entity::id)
        .containsExactly("nvidia");
    assertThat(Companies.of("Apple cresce", synopsis))
        .extracting(Entity::id)
        .containsExactly("apple");
  }

  @Test
  void entitiesAreValidAndMergeWithoutRepeating() {
    var all = Companies.in("Nvidia, Itaú e C6 Bank");
    assertThat(all).allMatch(e -> e.id().matches("[a-z0-9-]{1,100}"));
    var person = new Entity("person", "jensen-huang", "Jensen Huang");
    var nvidia = new Entity("company", "nvidia", "Nvidia");
    assertThat(Companies.merge(List.of(person, nvidia), all))
        .extracting(Entity::id)
        .containsExactly("jensen-huang", "nvidia", "itau", "c6-bank");
  }

  @Test
  void topicFiltersStartWithTheMostCitedCompanies() {
    assertThat(
            ContentAnalyticsRepository.mostCited(
                Stream.of("Apple", "Nvidia", "Nvidia", "Google", "Google", "AMD").toList()))
        .containsExactly("Google", "Nvidia", "AMD", "Apple");
  }

  @Test
  void feedAcceptsForeignOutletsButNotLookalikes() {
    var sources = java.util.regex.Pattern.compile(ContentRepository.FEED_SOURCES);
    for (String url :
        List.of(
            "https://techcrunch.com/2026/12/23/x/",
            "https://www.theverge.com/news/1/x",
            "https://g1.globo.com/economia/noticia/x.ghtml",
            "https://x.com/user/status/1"))
      assertThat(sources.matcher(url).find()).as(url).isTrue();
    for (String url :
        List.of(
            "https://techcrunch.com.evil.org/x",
            "https://eviltechcrunch.com/x",
            "https://evil.org/?u=https://techcrunch.com/x"))
      assertThat(sources.matcher(url).find()).as(url).isFalse();
  }

  @Test
  void recognizesPortugueseToAvoidTranslatingTwice() {
    for (String text :
        List.of(
            "Tesla entrega os primeiros robotáxis em Austin",
            "Apple lança novo iPhone com IA",
            "Nubank supera 130 milhões de clientes na América Latina"))
      assertThat(ArticleTranslation.isPortuguese(text)).as(text).isTrue();
    for (String text :
        List.of(
            "Tesla delivers its first robotaxis",
            "Capital One to buy Cars.com for about $993 million",
            "Do you need a new phone? The answer is no",
            "Nvidia unveils GPU"))
      assertThat(ArticleTranslation.isPortuguese(text)).as(text).isFalse();
  }
}
