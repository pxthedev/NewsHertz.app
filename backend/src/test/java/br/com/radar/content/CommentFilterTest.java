package br.com.radar.content;

import static org.assertj.core.api.Assertions.assertThat;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;

class CommentFilterTest {
  @ParameterizedTest
  @ValueSource(
      strings = {
        "Que porra é essa?",
        "PORRA!!!",
        "caralhoooo",
        "vai se f0d3r",
        "Filho da puta",
        "seu FDP",
        "p u t a",
        "p.u.t.a",
        "Cuzão",
        "viados",
        "retardado mental",
        "what the fuuuck",
        "you are a f@ggot",
        "n1gg3r",
        "$h1t... no, b1tch",
        "kill yourself",
        "Heil Hitler",
        "1488"
      })
  void blocksSlursAndSevereProfanityEvenDisguised(String text) {
    assertThat(CommentFilter.allows(text)).as(text).isFalse();
  }

  @ParameterizedTest
  @ValueSource(
      strings = {
        "Esse computador é ótimo",
        "A disputa entre Apple e Google esquentou",
        "Reputação da empresa caiu",
        "Uma fagulha no mercado de chips",
        "Cuidado com o novo golpe do Pix",
        "Cuiabá recebe data center",
        "O Níger anunciou um plano de internet via satélite",
        "Scunthorpe e Essex lideram o ranking",
        "Assessment de segurança da AWS",
        "Philip K. Dick previu isso",
        "Preço: R$ 4.999 no lançamento, 15% de desconto",
        "Documentação do Kotlin 2.1 saiu",
        "A bicicleta elétrica da Xiaomi",
        "Shitake? Não, cogumelo é outra matéria",
        ""
      })
  void allowsOrdinaryTextWithSimilarLetters(String text) {
    assertThat(CommentFilter.allows(text)).as(text).isTrue();
  }

  @Test
  void normalizesAccentsCaseAndLeetspeak() {
    assertThat(CommentFilter.normalize("CuZ4O  Ç@$3")).isEqualTo("cuzao case");
    assertThat(CommentFilter.blockedTerm("Seu c-u-z-a-o")).hasValue("cuzao");
  }
}
