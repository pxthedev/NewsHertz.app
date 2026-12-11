package br.com.radar;

import static org.assertj.core.api.Assertions.*;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

import br.com.radar.auth.SupabaseAdmin;
import br.com.radar.auth.SupabaseIdentityVerifier;
import com.fasterxml.jackson.databind.*;
import java.time.Instant;
import java.util.*;
import org.junit.jupiter.api.*;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;

/** Exigências da App Store: exclusão de conta, moderação de comentários e páginas legais. */
@SpringBootTest(
    properties = {
      "radar.security.secret=integration-test-secret-at-least-32-bytes-long",
      "radar.bootstrap.admin-email=editor@radar.test",
      "radar.bootstrap.admin-password=Admin-test-password-2026",
      "radar.security.auth-requests-per-minute=1000",
      "spring.datasource.url=${TEST_DATABASE_URL:jdbc:postgresql://127.0.0.1:15432/fionova_test}",
      "spring.datasource.username=${TEST_DATABASE_USER:postgres}",
      "spring.datasource.password=${TEST_DATABASE_PASSWORD:}",
      "radar.translation.gemini-key="
    })
@AutoConfigureMockMvc
@org.springframework.test.context.ContextConfiguration(
    initializers = ApiIntegrationTest.LocalDatabaseGuard.class)
class ComplianceIntegrationTest {
  @MockitoBean SupabaseIdentityVerifier verifier;
  @MockitoBean SupabaseAdmin supabaseAdmin;
  @MockitoBean br.com.radar.ingestion.RssFetcher rssFetcher;

  @Autowired MockMvc mvc;
  @Autowired ObjectMapper json;
  @Autowired JdbcTemplate jdbc;
  @Autowired br.com.radar.content.ContentCache contentCache;

  String admin, anonymous, articleId, path;

  @BeforeEach
  void setup() throws Exception {
    admin =
        postJson(
                "/v1/auth/login",
                Map.of("email", "editor@radar.test", "password", "Admin-test-password-2026"),
                200)
            .get("token")
            .asText();
    anonymous =
        postJson("/v1/auth/anonymous", Map.of("platform", "ios"), 200).get("token").asText();
    articleId = "conformidade-" + UUID.randomUUID().toString().substring(0, 8);
    path = "/v1/articles/" + articleId + "/comments";
    publish(articleId);
    contentCache.invalidateAll();
  }

  @Test
  void deletingTheAccountErasesEverythingAndRevokesTheSession() throws Exception {
    String email = "excluir-" + UUID.randomUUID().toString().substring(0, 8) + "@radar.test";
    String uid = "supabase:" + UUID.randomUUID();
    when(verifier.verify("delete-me-token"))
        .thenReturn(new SupabaseIdentityVerifier.Identity(uid, email, "Ana"));
    var tokens = postJson("/v1/auth/supabase", Map.of("accessToken", "delete-me-token"), 200);
    String token = tokens.get("token").asText();
    String me = id(token);
    String other = register("Outra");

    send(put("/v1/me/saved/" + articleId), token, Map.of("progress", 0.5))
        .andExpect(status().isNoContent());
    mvc.perform(
            post("/v1/me/reads/" + articleId + "/confirm")
                .header("Authorization", "Bearer " + token))
        .andExpect(status().isOk());
    send(post("/v1/me/push-tokens"), token, Map.of("token", "push-" + me, "platform", "ios"))
        .andExpect(status().isNoContent());
    postJson("/v1/waitlist", Map.of("email", email), 201);

    String mine = comment(token, "Meu comentário", null);
    String theirs = comment(other, "Comentário da outra conta", null);
    String replyToMine = comment(other, "Resposta ao meu", mine);
    mvc.perform(put(path + "/" + theirs + "/like").header("Authorization", "Bearer " + token))
        .andExpect(status().isOk());
    send(post(path + "/" + theirs + "/report"), token, Map.of("reason", "spam"))
        .andExpect(status().isNoContent());
    mvc.perform(
            post(path + "/" + theirs + "/block-author").header("Authorization", "Bearer " + token))
        .andExpect(status().isNoContent());
    mvc.perform(
            post(path + "/" + mine + "/block-author").header("Authorization", "Bearer " + other))
        .andExpect(status().isNoContent());

    mvc.perform(delete("/v1/me").header("Authorization", "Bearer " + token))
        .andExpect(status().isNoContent());

    mvc.perform(get("/v1/me").header("Authorization", "Bearer " + token))
        .andExpect(status().isUnauthorized());
    postJson("/v1/auth/refresh", Map.of("refreshToken", tokens.get("refreshToken").asText()), 401);
    verify(supabaseAdmin).deleteUser(uid);

    assertThat(count("select count(*) from fionova.users where id = ?", me)).isZero();
    for (String table :
        List.of(
            "emails", "sessions", "social_identities", "reader_events", "push_tokens", "outbox"))
      assertThat(count("select count(*) from fionova." + table + " where data->>'userId' = ?", me))
          .as(table)
          .isZero();
    for (String table : List.of("user_saved", "user_reads", "user_reading_days", "user_alerts"))
      assertThat(count("select count(*) from fionova." + table + " where owner_id = ?", me))
          .as(table)
          .isZero();
    assertThat(count("select count(*) from fionova.waitlist where data->>'email' = ?", email))
        .isZero();
    assertThat(count("select count(*) from fionova.outbox where data->>'to' = ?", email)).isZero();
    assertThat(count("select count(*) from fionova.article_comments where author_id = ?", me))
        .isZero();
    assertThat(
            count(
                "select count(*) from fionova.article_comments where id = ?",
                Long.parseLong(replyToMine)))
        .isZero();
    assertThat(count("select count(*) from fionova.article_comment_likes where user_id = ?", me))
        .isZero();
    assertThat(count("select count(*) from fionova.comment_reports where reporter_id = ?", me))
        .isZero();
    assertThat(
            count(
                "select count(*) from fionova.user_blocks where blocker_id = ? or blocked_id = ?",
                me,
                me))
        .isZero();
    // O comentário da outra conta continua lá, sem a curtida de quem saiu.
    mvc.perform(get(path).header("Authorization", "Bearer " + other))
        .andExpect(jsonPath("$.items.length()").value(1))
        .andExpect(jsonPath("$.items[0].id").value(theirs))
        .andExpect(jsonPath("$.items[0].likeCount").value(0));

    // Sessão anônima também pode se excluir.
    mvc.perform(delete("/v1/me").header("Authorization", "Bearer " + anonymous))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/me").header("Authorization", "Bearer " + anonymous))
        .andExpect(status().isUnauthorized());
  }

  @Test
  void commentsCanBeFilteredReportedBlockedAndModerated() throws Exception {
    String author = register("Autora");
    String authorId = id(author);
    String b = register("Bruno"), c = register("Carla"), d = register("Davi");

    var refused =
        send(post(path), author, Map.of("body", "Que p0rr4 é essa"))
            .andExpect(status().isUnprocessableEntity())
            .andReturn()
            .getResponse()
            .getContentAsString();
    assertThat(json.readTree(refused).get("error").get("message").asText())
        .isEqualTo("Seu comentário tem termos que não são permitidos. Edite e tente de novo.");
    String x = comment(author, "Esse computador disputa o mercado", null);
    String own = comment(b, "Comentário do Bruno", null);
    String reply = comment(d, "Resposta do Davi", x);

    // Validações da denúncia.
    send(post(path + "/" + own + "/report"), b, Map.of("reason", "spam"))
        .andExpect(status().isBadRequest());
    send(post(path + "/" + x + "/report"), anonymous, Map.of("reason", "spam"))
        .andExpect(status().isForbidden());
    send(post(path + "/" + x + "/report"), b, Map.of("reason", "xingamento"))
        .andExpect(status().isBadRequest());
    send(post(path + "/" + x + "/report"), b, Map.of("reason", "outro", "details", "a".repeat(501)))
        .andExpect(status().isBadRequest());
    send(post(path + "/999999999/report"), b, Map.of("reason", "spam"))
        .andExpect(status().isNotFound());

    // Quem denuncia deixa de ver; os outros continuam vendo até 3 denúncias distintas.
    for (int i = 0; i < 2; i++)
      send(post(path + "/" + x + "/report"), b, Map.of("reason", "spam", "details", "Propaganda"))
          .andExpect(status().isNoContent());
    assertThat(ids(b)).doesNotContain(x).contains(own);
    assertThat(ids(c)).contains(x);
    send(post(path + "/" + x + "/report"), c, Map.of("reason", "ofensivo"))
        .andExpect(status().isNoContent());
    assertThat(ids(anonymous)).contains(x);
    send(post(path + "/" + x + "/report"), d, Map.of("reason", "assedio"))
        .andExpect(status().isNoContent());
    assertThat(ids(anonymous)).doesNotContain(x);

    // Fila de moderação.
    mvc.perform(get("/v1/admin/comment-reports").header("Authorization", "Bearer " + b))
        .andExpect(status().isForbidden());
    var queue = reports();
    var entry = find(queue, x);
    assertThat(entry.get("reportCount").asInt()).isEqualTo(3);
    assertThat(entry.get("author").asText()).isEqualTo("Autora");
    assertThat(entry.get("authorId").asText()).isEqualTo(authorId);
    assertThat(entry.get("hiddenAt")).isNotNull();
    assertThat(json.convertValue(entry.get("reasons"), List.class))
        .containsExactlyInAnyOrder("spam", "ofensivo", "assedio");
    assertThat(json.convertValue(entry.get("details"), List.class)).containsExactly("Propaganda");

    mvc.perform(
            post("/v1/admin/comments/" + x + "/restore").header("Authorization", "Bearer " + admin))
        .andExpect(status().isNoContent());
    assertThat(ids(anonymous)).contains(x);
    assertThat(ids(b)).doesNotContain(x);
    assertThat(find(reports(), x)).isNull();

    // Bloqueio: some nos dois sentidos, inclusive na contagem de respostas.
    String e = register("Eva");
    String fromEva = comment(e, "Comentário da Eva", null);
    assertThat(item(e, x).get("replyCount").asInt()).isEqualTo(1);
    mvc.perform(post(path + "/" + x + "/block-author").header("Authorization", "Bearer " + author))
        .andExpect(status().isBadRequest());
    mvc.perform(
            post(path + "/" + x + "/block-author").header("Authorization", "Bearer " + anonymous))
        .andExpect(status().isForbidden());
    for (int i = 0; i < 2; i++)
      mvc.perform(post(path + "/" + x + "/block-author").header("Authorization", "Bearer " + e))
          .andExpect(status().isNoContent());
    mvc.perform(post(path + "/" + reply + "/block-author").header("Authorization", "Bearer " + d))
        .andExpect(status().isBadRequest());
    assertThat(ids(e)).doesNotContain(x).contains(fromEva);
    assertThat(ids(author)).doesNotContain(fromEva).contains(x);
    mvc.perform(get("/v1/me/blocks").header("Authorization", "Bearer " + e))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.length()").value(1))
        .andExpect(jsonPath("$[0].id").value(authorId))
        .andExpect(jsonPath("$[0].name").value("Autora"));
    mvc.perform(delete("/v1/me/blocks/" + authorId).header("Authorization", "Bearer " + e))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/me/blocks").header("Authorization", "Bearer " + e))
        .andExpect(jsonPath("$").isEmpty());
    assertThat(ids(e)).contains(x);
    mvc.perform(post(path + "/" + reply + "/block-author").header("Authorization", "Bearer " + e))
        .andExpect(status().isNoContent());
    assertThat(item(e, x).get("replyCount").asInt()).isZero();
    assertThat(item(anonymous, x).get("replyCount").asInt()).isEqualTo(1);

    // Ocultar e apagar pelo painel.
    mvc.perform(
            post("/v1/admin/comments/" + x + "/hide").header("Authorization", "Bearer " + admin))
        .andExpect(status().isNoContent());
    assertThat(ids(anonymous)).doesNotContain(x);
    mvc.perform(delete("/v1/admin/comments/" + x).header("Authorization", "Bearer " + admin))
        .andExpect(status().isNoContent());
    mvc.perform(delete("/v1/admin/comments/" + x).header("Authorization", "Bearer " + admin))
        .andExpect(status().isNotFound());
    mvc.perform(
            post("/v1/admin/comments/" + x + "/restore").header("Authorization", "Bearer " + admin))
        .andExpect(status().isNotFound());
  }

  @Test
  void legalPagesArePublicHtml() throws Exception {
    for (String page : List.of("/privacidade", "/termos", "/suporte"))
      mvc.perform(get(page))
          .andExpect(status().isOk())
          .andExpect(content().contentTypeCompatibleWith(MediaType.TEXT_HTML))
          .andExpect(
              content().string(org.hamcrest.Matchers.containsString("Pedro Marchese Voltarelli")))
          .andExpect(
              content()
                  .string(org.hamcrest.Matchers.containsString("pedrovoltarelli587@gmail.com")));
  }

  List<String> ids(String token) throws Exception {
    var items = getJson(path, token).get("items");
    var result = new ArrayList<String>();
    items.forEach(i -> result.add(i.get("id").asText()));
    return result;
  }

  JsonNode item(String token, String commentId) throws Exception {
    for (var i : getJson(path, token).get("items"))
      if (i.get("id").asText().equals(commentId)) return i;
    throw new AssertionError("Comentário " + commentId + " não está na lista");
  }

  JsonNode reports() throws Exception {
    return getJson("/v1/admin/comment-reports", admin);
  }

  static JsonNode find(JsonNode queue, String commentId) {
    for (var entry : queue) if (entry.get("commentId").asText().equals(commentId)) return entry;
    return null;
  }

  String comment(String token, String body, String parentId) throws Exception {
    var input = new HashMap<String, Object>(Map.of("body", body));
    if (parentId != null) input.put("parentId", Long.parseLong(parentId));
    var response =
        send(post(path), token, input)
            .andExpect(status().isCreated())
            .andReturn()
            .getResponse()
            .getContentAsString();
    return json.readTree(response).get("id").asText();
  }

  String register(String name) throws Exception {
    return postJson(
            "/v1/auth/register",
            Map.of(
                "name",
                name,
                "email",
                UUID.randomUUID() + "@radar.test",
                "password",
                "Compliance-test-password"),
            201)
        .get("token")
        .asText();
  }

  String id(String token) throws Exception {
    return getJson("/v1/me", token).get("id").asText();
  }

  long count(String sql, Object... args) {
    Long n = jdbc.queryForObject(sql, Long.class, args);
    return n == null ? 0 : n;
  }

  void publish(String id) throws Exception {
    var article =
        Map.ofEntries(
            Map.entry("id", id),
            Map.entry("title", "Matéria de conformidade " + id),
            Map.entry("summary", List.of("Primeiro ponto", "Segundo ponto", "Terceiro ponto")),
            Map.entry("body", "Texto da matéria de teste com fontes verificadas."),
            Map.entry("category", "chips"),
            Map.entry("detectedAt", Instant.now().minusSeconds(120).toString()),
            Map.entry("publishedAt", Instant.now().minusSeconds(60).toString()),
            Map.entry(
                "sources",
                List.of(Map.of("name", "Fonte de teste", "url", "https://g1.globo.com"))),
            Map.entry("sourceCount", 1),
            Map.entry("firstInBrazil", false),
            Map.entry("leadMinutes", 0),
            Map.entry("urgency", "normal"),
            Map.entry("confirmed", true),
            Map.entry("readingMinutes", 2),
            Map.entry("entities", List.of()));
    send(put("/v1/admin/articles/" + id), admin, article).andExpect(status().isNoContent());
  }

  ResultActions send(
      org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder request,
      String token,
      Object body)
      throws Exception {
    return mvc.perform(
        request
            .header("Authorization", "Bearer " + token)
            .contentType(MediaType.APPLICATION_JSON)
            .content(json.writeValueAsBytes(body)));
  }

  JsonNode getJson(String url, String token) throws Exception {
    return json.readTree(
        mvc.perform(get(url).header("Authorization", "Bearer " + token))
            .andExpect(status().isOk())
            .andReturn()
            .getResponse()
            .getContentAsString());
  }

  JsonNode postJson(String url, Object body, int status) throws Exception {
    return json.readTree(
        mvc.perform(
                post(url)
                    .contentType(MediaType.APPLICATION_JSON)
                    .content(json.writeValueAsBytes(body)))
            .andExpect(status().is(status))
            .andReturn()
            .getResponse()
            .getContentAsString());
  }
}
