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

  @org.springframework.test.context.bean.override.mockito.MockitoBean
  br.com.radar.billing.AsaasApi asaas;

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

    jdbc.update(
        "insert into fionova.user_audio_playlist (user_id, article_id) values (?, ?)",
        me,
        articleId);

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
    assertThat(count("select count(*) from fionova.user_audio_playlist where user_id = ?", me))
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
  void deletingTheAccountCancelsTheProSubscriptionFirst() throws Exception {
    String token = register("Assinante");
    String me = id(token);
    jdbc.update(
        "update fionova.users set data = data || ?::jsonb where owner_id = '' and id = ?",
        "{\"asaasSubscriptionId\":\"sub_del\"}",
        me);

    // Sem a confirmação da Asaas a conta fica: apagada, ninguém mais cancelaria a cobrança.
    org.mockito.Mockito.doThrow(new br.com.radar.billing.AsaasApi.Failure(503, "asaas_io"))
        .doNothing()
        .when(asaas)
        .cancelSubscription("sub_del");
    mvc.perform(delete("/v1/me").header("Authorization", "Bearer " + token))
        .andExpect(status().isBadGateway())
        .andExpect(jsonPath("$.error.code").value("billing_failed"));
    assertThat(id(token)).isEqualTo(me);

    mvc.perform(delete("/v1/me").header("Authorization", "Bearer " + token))
        .andExpect(status().isNoContent());
    verify(asaas, org.mockito.Mockito.times(2)).cancelSubscription("sub_del");
    assertThat(count("select count(*) from fionova.users where id = ?", me)).isZero();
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

  @Test
  void communityPostsRepliesLikesAndFollows() throws Exception {
    String ana = register("Ana"), bia = register("Bia");
    String anaId = id(ana), biaId = id(bia);

    // Sessão sem conta lê, mas não participa.
    getJson("/v1/community/posts", anonymous);
    send(post("/v1/community/posts"), anonymous, Map.of("body", "Oi"))
        .andExpect(status().isForbidden());
    send(post("/v1/community/posts"), ana, Map.of("body", "   "))
        .andExpect(status().isBadRequest());
    send(post("/v1/community/posts"), ana, Map.of("body", "a".repeat(501)))
        .andExpect(status().isBadRequest());
    send(post("/v1/community/posts"), ana, Map.of("body", "Que p0rr4 é essa"))
        .andExpect(status().isUnprocessableEntity());

    String first = communityPost(ana, "  Primeira publicação ", null);
    String reply = communityPost(bia, "Boa!", first);
    send(post("/v1/community/posts"), ana, Map.of("body", "x", "parentId", Long.parseLong(reply)))
        .andExpect(status().isBadRequest());
    var seen = getJson("/v1/community/posts/" + first, bia);
    assertThat(seen.get("body").asText()).isEqualTo("Primeira publicação");
    assertThat(seen.get("replyCount").asInt()).isEqualTo(1);
    assertThat(seen.get("mine").asBoolean()).isFalse();
    assertThat(ids("/v1/community/posts/" + first + "/replies", ana)).containsExactly(reply);
    // Respostas não aparecem soltas no feed nem no perfil.
    assertThat(ids("/v1/community/posts", ana)).contains(first).doesNotContain(reply);
    assertThat(ids("/v1/community/users/" + biaId + "/posts", ana)).isEmpty();

    // Curtir duas vezes conta uma.
    for (int i = 0; i < 2; i++)
      auth(put("/v1/community/posts/" + first + "/like"), bia)
          .andExpect(jsonPath("$.likeCount").value(1));
    auth(delete("/v1/community/posts/" + first + "/like"), bia)
        .andExpect(jsonPath("$.likeCount").value(0));

    // Seguir.
    assertThat(ids("/v1/community/posts?feed=following", bia)).isEmpty();
    auth(put("/v1/community/users/" + biaId + "/follow"), bia).andExpect(status().isBadRequest());
    auth(put("/v1/community/users/ninguem/follow"), bia).andExpect(status().isNotFound());
    for (int i = 0; i < 2; i++)
      auth(put("/v1/community/users/" + anaId + "/follow"), bia)
          .andExpect(jsonPath("$.followers").value(1));
    assertThat(ids("/v1/community/posts?feed=following", bia)).containsExactly(first);
    var profile = getJson("/v1/community/users/" + anaId, bia);
    assertThat(profile.get("followedByMe").asBoolean()).isTrue();
    assertThat(profile.get("posts").asInt()).isEqualTo(1);
    assertThat(profile.has("email")).isFalse();
    auth(delete("/v1/community/users/" + anaId + "/follow"), bia)
        .andExpect(jsonPath("$.followers").value(0));

    // Só quem publicou apaga; as respostas vão junto.
    auth(delete("/v1/community/posts/" + first), bia).andExpect(status().isNotFound());
    auth(delete("/v1/community/posts/" + first), ana).andExpect(status().isNoContent());
    auth(get("/v1/community/posts/" + reply), bia).andExpect(status().isNotFound());
  }

  @Test
  void peopleHaveAUniqueHandleAndCanBeFound() throws Exception {
    String tag = "z" + UUID.randomUUID().toString().substring(0, 6);
    String ana = register("Análu Çouto " + tag), bia = register("Bia " + tag);
    String anaId = id(ana), biaId = id(bia);
    String anaHandle = getJson("/v1/me", ana).get("handle").asText();
    assertThat(anaHandle).startsWith("analucouto" + tag.substring(0, 5));
    assertThat(getJson("/v1/me", ana).get("handle").asText()).isEqualTo(anaHandle);
    assertThat(getJson("/v1/me", anonymous).path("handle").isTextual()).isFalse();
    // Mesmo nome, @ diferente.
    String twin = register("Análu Çouto " + tag);
    assertThat(getJson("/v1/me", twin).get("handle").asText()).isNotEqualTo(anaHandle);

    send(put("/v1/me"), bia, Map.of("name", "Bia " + tag, "bio", "", "handle", "@" + anaHandle))
        .andExpect(status().isConflict())
        .andExpect(jsonPath("$.error.code").value("handle_taken"));
    for (String bad : List.of("ab", "com espaço", "joão", "1234", "newshertz_br", "suporte"))
      send(put("/v1/me"), bia, Map.of("name", "Bia", "bio", "", "handle", bad))
          .andExpect(status().isBadRequest());
    String mine = "bia_" + tag;
    send(
            put("/v1/me"),
            bia,
            Map.of("name", "Bia " + tag, "bio", "", "handle", "@" + mine.toUpperCase()))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.handle").value(mine));
    // Versão antiga do app não manda o @: ele continua.
    send(put("/v1/me"), bia, Map.of("name", "Bia " + tag, "bio", "Oi"))
        .andExpect(jsonPath("$.handle").value(mine));

    assertThat(people(ana, "@" + mine.substring(0, 8))).containsExactly(biaId);
    assertThat(people(ana, mine)).containsExactly(biaId);
    assertThat(people(ana, mine.replace('_', 'x'))).isEmpty(); // "_" não é curinga
    assertThat(people(ana, "%%")).isEmpty();
    assertThat(people(bia, "analu couto " + tag)).contains(anaId, id(twin)).hasSize(2);
    assertThat(people(bia, tag)).contains(anaId, biaId); // qualquer palavra do nome
    assertThat(people(bia, "@" + tag)).isEmpty(); // com @, só pelo @
    assertThat(people(bia, "a")).isEmpty();
    auth(get("/v1/community/users").param("q", mine), anonymous).andExpect(status().isForbidden());
    var found = getJson("/v1/community/users?q=" + mine, ana).get("items").get(0);
    assertThat(found.get("handle").asText()).isEqualTo(mine);
    assertThat(found.has("email")).isFalse();

    // Quem a pessoa segue vem primeiro; o bloqueio esconde dos dois lados.
    auth(put("/v1/community/users/" + id(twin) + "/follow"), bia).andExpect(status().isOk());
    assertThat(people(bia, "analu couto " + tag)).containsExactly(id(twin), anaId);
    String post = communityPost(bia, "Oi", null);
    assertThat(getJson("/v1/community/posts/" + post, ana).get("authorHandle").asText())
        .isEqualTo(mine);
    assertThat(getJson("/v1/community/users/" + biaId, ana).get("handle").asText()).isEqualTo(mine);
    auth(post("/v1/community/users/" + anaId + "/block"), bia).andExpect(status().isNoContent());
    assertThat(people(ana, mine)).isEmpty();
    assertThat(people(bia, anaHandle)).doesNotContain(anaId);

    // O @ de uma conta excluída fica livre.
    auth(delete("/v1/me"), bia).andExpect(status().isNoContent());
    send(put("/v1/me"), ana, Map.of("name", "Ana", "bio", "", "handle", mine))
        .andExpect(status().isOk());
  }

  List<String> people(String token, String query) throws Exception {
    var result =
        auth(get("/v1/community/users").param("q", query), token)
            .andExpect(status().isOk())
            .andReturn()
            .getResponse()
            .getContentAsString();
    var ids = new ArrayList<String>();
    json.readTree(result).get("items").forEach(i -> ids.add(i.get("id").asText()));
    return ids;
  }

  @Test
  void communityPagesWithoutRepeatingAndLimitsTheRate() throws Exception {
    String ana = register("Ana");
    String anaId = id(ana);
    jdbc.update(
        "insert into fionova.community_posts (author_id, body, created_at)"
            + " select ?, 'Post ' || n, now() - interval '1 hour' from generate_series(1, 25) n",
        anaId);
    String posts = "/v1/community/users/" + anaId + "/posts";
    var page = getJson(posts, ana);
    assertThat(page.get("items").size()).isEqualTo(20);
    var all = new HashSet<>(ids(posts, ana));
    var rest = getJson(posts + "?before=" + page.get("nextCursor").asText(), ana);
    assertThat(rest.get("items").size()).isEqualTo(5);
    assertThat(rest.path("nextCursor").isNull() || rest.path("nextCursor").isMissingNode())
        .isTrue();
    rest.get("items").forEach(i -> all.add(i.get("id").asText()));
    assertThat(all).hasSize(25);

    for (int i = 0; i < 6; i++) communityPost(ana, "Rápida " + i, null);
    send(post("/v1/community/posts"), ana, Map.of("body", "Mais uma"))
        .andExpect(status().isTooManyRequests());
  }

  @Test
  void communityIsModeratedBlockedAndErasedWithTheAccount() throws Exception {
    String ana = register("Ana"), bia = register("Bia"), caio = register("Caio");
    String davi = register("Davi");
    String anaId = id(ana), biaId = id(bia);
    String post = communityPost(ana, "Publicação da Ana", null);
    String url = "/v1/community/posts/" + post;

    send(post(url + "/report"), ana, Map.of("reason", "spam")).andExpect(status().isBadRequest());
    send(post(url + "/report"), bia, Map.of("reason", "nada")).andExpect(status().isBadRequest());
    for (int i = 0; i < 2; i++)
      send(post(url + "/report"), bia, Map.of("reason", "spam")).andExpect(status().isNoContent());
    // Some para quem denunciou e continua para os outros.
    auth(get(url), bia).andExpect(status().isNotFound());
    auth(get(url), caio).andExpect(status().isOk());
    send(post(url + "/report"), caio, Map.of("reason", "ofensivo"))
        .andExpect(status().isNoContent());
    send(post(url + "/report"), davi, Map.of("reason", "outro")).andExpect(status().isNoContent());
    auth(get(url), ana).andExpect(status().isNotFound());

    auth(get("/v1/admin/community/reports"), ana).andExpect(status().isForbidden());
    var report = getJson("/v1/admin/community/reports", admin);
    var mine = new ArrayList<JsonNode>();
    report.forEach(
        r -> {
          if (r.get("postId").asText().equals(post)) mine.add(r);
        });
    assertThat(mine).hasSize(1);
    assertThat(mine.getFirst().get("reportCount").asInt()).isEqualTo(3);
    assertThat(mine.getFirst().get("hidden").asBoolean()).isTrue();
    auth(post("/v1/admin/community/posts/" + post + "/restore"), admin)
        .andExpect(status().isNoContent());
    auth(get(url), ana).andExpect(status().isOk());

    // Bloquear desfaz o seguir e esconde os dois lados.
    auth(put("/v1/community/users/" + anaId + "/follow"), bia).andExpect(status().isOk());
    auth(put("/v1/community/users/" + biaId + "/follow"), ana).andExpect(status().isOk());
    auth(post("/v1/community/users/" + anaId + "/block"), bia).andExpect(status().isNoContent());
    auth(get("/v1/community/users/" + anaId), bia).andExpect(status().isNotFound());
    auth(get("/v1/community/users/" + biaId), ana).andExpect(status().isNotFound());
    assertThat(count("select count(*) from fionova.community_follows where follower_id = ?", biaId))
        .isZero();

    auth(put("/v1/community/users/" + anaId + "/follow"), caio).andExpect(status().isOk());
    auth(put(url + "/like"), ana).andExpect(status().isOk());
    auth(delete("/v1/me"), ana).andExpect(status().isNoContent());
    for (String query :
        List.of(
            "community_posts where author_id = ?",
            "community_likes where user_id = ?",
            "community_reports where reporter_id = ?",
            "community_follows where followed_id = ?",
            "community_follows where follower_id = ?"))
      assertThat(count("select count(*) from fionova." + query, anaId)).as(query).isZero();
  }

  @Test
  void communityPostsCarryPhotos() throws Exception {
    String ana = register("Ana"), bia = register("Bia");
    String photo = photo(1600, 800);
    var response =
        send(
                post("/v1/community/posts"),
                ana,
                Map.of("body", "Olha isso", "photos", List.of(photo, photo(300, 400))))
            .andExpect(status().isCreated())
            .andReturn()
            .getResponse()
            .getContentAsString();
    String id = json.readTree(response).get("id").asText();
    var images = getJson("/v1/community/posts/" + id, bia).get("images");
    assertThat(images).hasSize(2);
    assertThat(images.get(0).get("width").asInt()).isEqualTo(1280);
    assertThat(images.get(0).get("height").asInt()).isEqualTo(640);
    assertThat(images.get(1).get("height").asInt()).isEqualTo(400);

    // Abre sem login (o app usa o endereço direto) e some quando a moderação oculta.
    String url = images.get(0).get("url").asText();
    mvc.perform(get(url))
        .andExpect(status().isOk())
        .andExpect(header().string("Content-Type", "image/jpeg"));
    auth(post("/v1/admin/community/posts/" + id + "/hide"), admin)
        .andExpect(status().isNoContent());
    mvc.perform(get(url)).andExpect(status().isNotFound());
    String forModeration = url.replace("/v1/community/", "/v1/admin/community/");
    auth(get(forModeration), admin).andExpect(status().isOk());
    auth(get(forModeration), bia).andExpect(status().isForbidden());

    // Só foto vale; nada, arquivo estranho e fotos demais não.
    send(post("/v1/community/posts"), ana, Map.of("photos", List.of(photo)))
        .andExpect(status().isCreated());
    send(post("/v1/community/posts"), ana, Map.of("photos", List.of()))
        .andExpect(status().isBadRequest());
    send(post("/v1/community/posts"), ana, Map.of("body", "x", "photos", List.of("b2k=")))
        .andExpect(status().isBadRequest());
    send(
            post("/v1/community/posts"),
            ana,
            Map.of("body", "x", "photos", java.util.Collections.nCopies(5, photo)))
        .andExpect(status().isBadRequest());

    auth(delete("/v1/me"), ana).andExpect(status().isNoContent());
    assertThat(count("select count(*) from fionova.community_images where post_id = ?::bigint", id))
        .isZero();
  }

  private static String photo(int width, int height) throws Exception {
    var image =
        new java.awt.image.BufferedImage(width, height, java.awt.image.BufferedImage.TYPE_INT_RGB);
    var out = new java.io.ByteArrayOutputStream();
    javax.imageio.ImageIO.write(image, "png", out);
    return java.util.Base64.getEncoder().encodeToString(out.toByteArray());
  }

  @Test
  void feedAndNewCountAgreeEvenPastTheSharedList() throws Exception {
    String since = Instant.now().minusSeconds(61).toString();
    for (int i = 0; i < 45; i++) publish("lote-" + UUID.randomUUID().toString().substring(0, 12));
    String url = "/v1/feed/new-count?since=" + since;
    long expected =
        count(
            "select count(*) from fionova.articles where (data->>'publishedAt')::timestamptz"
                + " > ?::timestamptz and data->>'status' is distinct from 'DRAFT'",
            since);
    assertThat(expected).isGreaterThanOrEqualTo(45);
    assertThat(getJson(url, anonymous).get("count").asLong()).isEqualTo(expected);
    // Matéria nova aparece na hora: publicar limpa a lista guardada.
    String latest = "ultima-" + UUID.randomUUID().toString().substring(0, 8);
    publish(latest);
    assertThat(getJson(url, anonymous).get("count").asLong()).isEqualTo(expected + 1);
    var seen = new HashSet<String>();
    var page = getJson("/v1/feed?limit=20", anonymous);
    page.get("items").forEach(i -> assertThat(seen.add(i.get("id").asText())).isTrue());
    assertThat(seen).contains(latest);
    getJson("/v1/feed?limit=20&cursor=" + page.get("nextCursor").asText(), anonymous)
        .get("items")
        .forEach(i -> assertThat(seen.add(i.get("id").asText())).isTrue());
    assertThat(seen).hasSize(40);
  }

  String communityPost(String token, String body, String parentId) throws Exception {
    var input = new HashMap<String, Object>(Map.of("body", body));
    if (parentId != null) input.put("parentId", Long.parseLong(parentId));
    return json.readTree(
            send(post("/v1/community/posts"), token, input)
                .andExpect(status().isCreated())
                .andReturn()
                .getResponse()
                .getContentAsString())
        .get("id")
        .asText();
  }

  List<String> ids(String url, String token) throws Exception {
    var ids = new ArrayList<String>();
    getJson(url, token).get("items").forEach(i -> ids.add(i.get("id").asText()));
    return ids;
  }

  ResultActions auth(
      org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder request,
      String token)
      throws Exception {
    return mvc.perform(request.header("Authorization", "Bearer " + token));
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
