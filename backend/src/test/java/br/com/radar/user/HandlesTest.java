package br.com.radar.user;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import br.com.radar.common.ApiException;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;

class HandlesTest {
  @Test
  void acceptsWithOrWithoutTheAtSign() {
    assertThat(Handles.validated(" @Ana_Lima2 ", false)).isEqualTo("ana_lima2");
    assertThat(Handles.validated("abc", false)).isEqualTo("abc");
  }

  @ParameterizedTest
  @ValueSource(
      strings = {
        "",
        "@",
        "ab",
        "123",
        "ana lima",
        "ana.lima",
        "joão",
        "@@ana",
        "abcdefghijklmnopqrstu",
        "admin",
        "Suporte",
        "_admin_",
        "newshertz",
        "news_hertz_br",
        "p_u_t_a",
        "caralho"
      })
  void refusesInvalidReservedAndOffensive(String handle) {
    assertThatThrownBy(() -> Handles.validated(handle, false)).isInstanceOf(ApiException.class);
  }

  @Test
  void onlyTheOwnerUsesTheAppName() {
    assertThat(Handles.validated("newshertz", true)).isEqualTo("newshertz");
  }

  @Test
  void startsFromTheName() {
    assertThat(Handles.base("João da Silva")).isEqualTo("joaodasilva");
    assertThat(Handles.base("Maria Aparecida dos Santos")).isEqualTo("mariaaparecidad");
    for (String name : new String[] {null, "", "李", "Jo", "2026", "Suporte", "NewsHertz Oficial"})
      assertThat(Handles.base(name)).as(String.valueOf(name)).isEqualTo("leitor");
  }
}
