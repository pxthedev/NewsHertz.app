package br.com.radar;

import static br.com.radar.common.PostgresStore.await;
import static org.assertj.core.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

import br.com.radar.common.PostgresStore;
import com.fasterxml.jackson.databind.*;
import java.util.*;
import org.junit.jupiter.api.*;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;

@SpringBootTest(
    properties = {
      "radar.security.secret=integration-test-secret-at-least-32-bytes-long",
      "radar.security.auth-requests-per-minute=1000",
      "radar.waitlist.limit=3",
      "radar.waitlist.app-url=https://news.dev/app",
      "spring.datasource.url=${TEST_DATABASE_URL:jdbc:postgresql://127.0.0.1:15432/fionova_test}",
      "spring.datasource.username=${TEST_DATABASE_USER:postgres}",
      "spring.datasource.password=${TEST_DATABASE_PASSWORD:}"
    })
@AutoConfigureMockMvc
@org.springframework.test.context.ContextConfiguration(
    initializers = ApiIntegrationTest.LocalDatabaseGuard.class)
class WaitlistIntegrationTest {
  @org.springframework.test.context.bean.override.mockito.MockitoBean
  br.com.radar.auth.SupabaseIdentityVerifier verifier;

  @org.springframework.test.context.bean.override.mockito.MockitoBean
  br.com.radar.ingestion.RssFetcher rssFetcher;

  @Autowired MockMvc mvc;
  @Autowired ObjectMapper json;
  @Autowired PostgresStore db;
  String run;

  @BeforeEach
  void clean() {
    for (String collection : List.of("waitlist", "outbox"))
      for (var doc : db.query(db.collection(collection))) await(doc.getReference().delete());
    await(db.doc("system", "waitlist").delete());
    run = UUID.randomUUID().toString().substring(0, 8);
  }

  String email(String name) {
    return name + "-" + run + "@news.test";
  }

  @Test
  void fillsUpToTheLimitAndQueuesOneEmailPerPerson() throws Exception {
    assertThat(getJson("/v1/waitlist").get("remaining").asLong()).isEqualTo(3);

    var first = join(email("ana"), 201);
    assertThat(first.get("position").asLong()).isEqualTo(1);
    assertThat(first.get("remaining").asLong()).isEqualTo(2);
    assertThat(first.get("alreadyJoined").asBoolean()).isFalse();

    // Repetir o email (com outra caixa) devolve a mesma vaga e não manda outro email.
    var again = join(email("ana").toUpperCase(), 201);
    assertThat(again.get("position").asLong()).isEqualTo(1);
    assertThat(again.get("alreadyJoined").asBoolean()).isTrue();

    join(email("bia"), 201);
    assertThat(join(email("caio"), 201).get("remaining").asLong()).isZero();

    var full = join(email("davi"), 409);
    assertThat(full.get("error").get("code").asText()).isEqualTo("waitlist_full");
    assertThat(getJson("/v1/waitlist").get("taken").asLong()).isEqualTo(3);

    var outbox = db.query(db.collection("outbox"));
    assertThat(outbox).hasSize(3);
    var welcome =
        outbox.stream()
            .filter(d -> email("ana").equals(d.getString("to")))
            .findFirst()
            .orElseThrow();
    assertThat(welcome.getString("subject")).contains("nº 1");
    assertThat(welcome.getString("body")).contains("crie sua conta no app");
    assertThat(welcome.getString("html")).contains("https://news.dev/app");
  }

  @Test
  void onlyTheSiteCanUseTheListFromTheBrowser() throws Exception {
    for (String origin :
        List.of(
            "https://www.newshertz.app",
            "https://newshertz.app",
            "https://newshertz.vercel.app",
            "http://localhost:4173")) {
      mvc.perform(get("/v1/waitlist").header("Origin", origin))
          .andExpect(status().isOk())
          .andExpect(header().string("Access-Control-Allow-Origin", origin));
      mvc.perform(
              options("/v1/waitlist")
                  .header("Origin", origin)
                  .header("Access-Control-Request-Method", "POST")
                  .header("Access-Control-Request-Headers", "content-type"))
          .andExpect(status().isOk())
          .andExpect(header().string("Access-Control-Allow-Origin", origin));
    }
    mvc.perform(get("/v1/waitlist").header("Origin", "https://outro-site.example"))
        .andExpect(status().isForbidden());
  }

  @Test
  void accountWithTheSameEmailGetsTheFounderBadge() throws Exception {
    join(email("fundador"), 201);
    var founder = register(email("fundador"));
    var profile = me(founder);
    assertThat(profile.get("founder").asBoolean()).isTrue();
    assertThat(profile.get("founderNumber").asLong()).isEqualTo(1);

    var outsider = register(email("fora"));
    assertThat(me(outsider).get("founder").asBoolean()).isFalse();
  }

  @Test
  void existingAccountGetsTheBadgeWhenJoining() throws Exception {
    var token = register(email("antiga"));
    assertThat(me(token).get("founder").asBoolean()).isFalse();
    assertThat(join(email("antiga"), 201).get("founder").asBoolean()).isTrue();
    assertThat(me(token).get("founderNumber").asLong()).isEqualTo(1);
  }

  @Test
  void appCommunityButtonPutsTheAccountEmailOnTheList() throws Exception {
    var token = register(email("app"));
    for (int i = 0; i < 2; i++)
      mvc.perform(post("/v1/waitlist/community").header("Authorization", "Bearer " + token))
          .andExpect(status().isNoContent());
    assertThat(getJson("/v1/waitlist").get("taken").asLong()).isEqualTo(1);
    assertThat(me(token).get("founderNumber").asLong()).isEqualTo(1);
  }

  @Test
  void appCommunityButtonDoesNotFailWhenTheListIsFull() throws Exception {
    join(email("a"), 201);
    join(email("b"), 201);
    join(email("c"), 201);
    var token = register(email("atrasado"));
    mvc.perform(post("/v1/waitlist/community").header("Authorization", "Bearer " + token))
        .andExpect(status().isNoContent());
    assertThat(me(token).get("founder").asBoolean()).isFalse();
  }

  @Test
  void anonymousInterestJoinsTheListWhenTheAccountIsCreated() throws Exception {
    var anonymous =
        postJson("/v1/auth/anonymous", Map.of("platform", "android"), 200).get("token").asText();
    mvc.perform(post("/v1/waitlist/community").header("Authorization", "Bearer " + anonymous))
        .andExpect(status().isNoContent());
    assertThat(getJson("/v1/waitlist").get("taken").asLong()).isZero();
    mvc.perform(
            post("/v1/auth/upgrade")
                .header("Authorization", "Bearer " + anonymous)
                .contentType(MediaType.APPLICATION_JSON)
                .content(
                    json.writeValueAsBytes(
                        Map.of(
                            "email", email("convertido"),
                            "password", "Senha-de-teste-2026",
                            "name", "Leitor"))))
        .andExpect(status().isCreated());
    assertThat(getJson("/v1/waitlist").get("taken").asLong()).isEqualTo(1);
  }

  @Test
  void rejectsBotsAndInvalidEmails() throws Exception {
    postJson("/v1/waitlist", Map.of("email", email("robo"), "website", "http://spam.test"), 400);
    postJson("/v1/waitlist", Map.of("email", "nao-e-email"), 400);
    assertThat(getJson("/v1/waitlist").get("taken").asLong()).isZero();
  }

  JsonNode join(String address, int status) throws Exception {
    return postJson("/v1/waitlist", Map.of("email", address), status);
  }

  String register(String address) throws Exception {
    return postJson(
            "/v1/auth/register",
            Map.of("email", address, "password", "Senha-de-teste-2026", "name", "Leitor"),
            201)
        .get("token")
        .asText();
  }

  JsonNode me(String token) throws Exception {
    return json.readTree(
        mvc.perform(get("/v1/me").header("Authorization", "Bearer " + token))
            .andExpect(status().isOk())
            .andReturn()
            .getResponse()
            .getContentAsString());
  }

  JsonNode getJson(String path) throws Exception {
    return json.readTree(
        mvc.perform(get(path))
            .andExpect(status().isOk())
            .andReturn()
            .getResponse()
            .getContentAsString());
  }

  JsonNode postJson(String path, Object body, int status) throws Exception {
    return json.readTree(
        mvc.perform(
                post(path)
                    .contentType(MediaType.APPLICATION_JSON)
                    .content(json.writeValueAsBytes(body)))
            .andExpect(status().is(status))
            .andReturn()
            .getResponse()
            .getContentAsString());
  }
}
