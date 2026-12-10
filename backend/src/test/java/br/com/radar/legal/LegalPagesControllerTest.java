package br.com.radar.legal;

import static org.hamcrest.Matchers.containsString;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

import org.junit.jupiter.api.Test;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

class LegalPagesControllerTest {
  private final MockMvc mvc = MockMvcBuilders.standaloneSetup(new LegalPagesController()).build();

  @Test
  void servesTheThreePagesAsUtf8Html() throws Exception {
    for (String page : new String[] {"/privacidade", "/termos", "/suporte"})
      mvc.perform(get(page))
          .andExpect(status().isOk())
          .andExpect(header().string("Content-Type", "text/html;charset=UTF-8"))
          .andExpect(content().string(containsString("<html lang=\"pt-BR\">")))
          .andExpect(content().string(containsString("Pedro Marchese Voltarelli")))
          .andExpect(content().string(containsString("9 de dezembro de 2026")))
          .andExpect(content().string(containsString("href=\"/privacidade\"")))
          .andExpect(content().string(containsString("href=\"/termos\"")))
          .andExpect(content().string(containsString("href=\"/suporte\"")));
  }

  @Test
  void termsReferenceTheAppleStandardEula() throws Exception {
    mvc.perform(get("/termos"))
        .andExpect(
            content()
                .string(
                    containsString(
                        "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")));
  }
}
