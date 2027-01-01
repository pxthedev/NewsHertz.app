package br.com.radar.ingestion;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

import br.com.radar.content.GeminiClient;
import br.com.radar.ingestion.AiRelevance.Item;
import br.com.radar.ingestion.AiRelevance.Verdict;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.util.List;
import org.junit.jupiter.api.Test;

class AiRelevanceTest {
  private final GeminiClient gemini = mock(GeminiClient.class);
  private final AiRelevance relevance = new AiRelevance(gemini);
  private final List<Item> items =
      List.of(
          new Item("OpenAI lança modelo", null), new Item("Neymar publica vídeo de IA", "Craque"));

  private void answers(String json) throws Exception {
    when(gemini.configured()).thenReturn(true);
    when(gemini.generate(any(), any(), any(), any(), any()))
        .thenReturn(new ObjectMapper().readTree(json));
  }

  @Test
  void keepsTheOrderOfTheItems() throws Exception {
    answers("{\"verdicts\":[\"AI\",\"OFF\"]}");
    assertThat(relevance.judge(items)).contains(List.of(Verdict.AI, Verdict.OFF));
  }

  @Test
  void ignoresAnswersThatDoNotFit() throws Exception {
    answers("{\"verdicts\":[\"AI\"]}");
    assertThat(relevance.judge(items)).isEmpty();
    answers("{\"verdicts\":[\"AI\",\"TALVEZ\"]}");
    assertThat(relevance.judge(items)).isEmpty();
    when(gemini.generate(any(), any(), any(), any(), any()))
        .thenThrow(new GeminiClient.Failure("http_429"));
    assertThat(relevance.judge(items)).isEmpty();
    when(gemini.configured()).thenReturn(false);
    assertThat(relevance.judge(items)).isEmpty();
  }

  @Test
  void everyG1StoryIsJudgedWithTheRulesOfItsTopic() throws Exception {
    String g1 = "https://g1.globo.com/mg/sul-de-minas/noticia/a.ghtml";
    assertThat(AiRelevance.needed("bigtech", g1)).isTrue();
    assertThat(AiRelevance.needed("ia", "https://www.cnnbrasil.com.br/tecnologia/a")).isTrue();
    assertThat(AiRelevance.needed("bigtech", "https://www.cnnbrasil.com.br/tecnologia/a"))
        .isFalse();
    assertThat(AiRelevance.needed("bigtech", "https://g1.globo.com.evil.io/a")).isFalse();

    answers("{\"verdicts\":[\"OFF\"]}");
    assertThat(relevance.judge("bigtech", "Previsão do tempo em Itaú de Minas", ""))
        .contains(Verdict.OFF);
    assertThat(relevance.judge("ia", "Neymar publica vídeo de IA", "")).contains(Verdict.OFF);
    var rules = org.mockito.ArgumentCaptor.forClass(String.class);
    org.mockito.Mockito.verify(gemini, org.mockito.Mockito.times(2))
        .generate(rules.capture(), any(), any(), any(), any());
    assertThat(rules.getAllValues().get(0)).contains("weather forecasts");
    assertThat(rules.getAllValues().get(1)).contains("Artificial Intelligence");
  }

  @Test
  void lowercaseIaIsAVerbNotATopic() {
    assertThat(TechFeeds.category("Polícia apura morte de jovem", "Ele ia para casa.", null))
        .isNull();
    assertThat(TechFeeds.category("Como a IA muda o trabalho", "", null)).isEqualTo("ia");
    assertThat(TechFeeds.category("New AI tools for work", "", null)).isEqualTo("ia");
    assertThat(TechFeeds.withoutAi("Óculos de IA e o novo iPhone")).isEqualTo("gadgets");
    assertThat(TechFeeds.withoutAi("Após onda de IA, lojas racham")).isEqualTo("bigtech");
  }
}
