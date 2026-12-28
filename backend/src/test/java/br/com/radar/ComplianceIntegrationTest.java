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

  @Autowired br.com.radar.community.CommunityNotifications communityNotifications;
  @Autowired br.com.radar.user.UserRepository userRepository;
  @Autowired br.com.radar.content.ContentRepository contentRepository;
  @Autowired br.com.radar.common.PostgresStore store;
  @Autowired br.com.radar.common.JsonStore jsonStore;
  @Autowired br.com.radar.delivery.PushSender pushSender;

  List<JsonNode> alerts(String token) throws Exception {
    var out = new ArrayList<JsonNode>();
    getJson("/v1/me/alerts", token).get("items").forEach(out::add);
    return out;
  }

  Map<String, Object> prefs(Object... changes) {
    var prefs =
        new HashMap<String, Object>(
            Map.of(
                "topics",
                List.of(),
                "alertLevel",
                "balanced",
                "digestTimes",
                List.of(),
                "showRumors",
                false,
                "urgentAlerts",
                true,
                "followedEntities",
                List.of()));
    for (int i = 0; i < changes.length; i += 2) prefs.put((String) changes[i], changes[i + 1]);
    return prefs;
  }

  /** Web Push de mentira: guarda o que seria enviado. */
  br.com.radar.delivery.PushDevices devices(List<Map<String, ?>> sent) {
    var client =
        new br.com.radar.delivery.WebPushClient(json, "", "", "") {
          @Override
          public boolean configured() {
            return true;
          }

          @Override
          public Result send(Subscription to, Map<String, ?> message) {
            sent.add(message);
            return Result.SENT;
          }
        };
    return new br.com.radar.delivery.PushDevices(store, jsonStore, client, pushSender);
  }

  void installPwa(String token) throws Exception {
    String subscription =
        json.writeValueAsString(
            Map.of(
                "endpoint",
                "https://web.push.apple.com/" + UUID.randomUUID(),
                "p256dh",
                "p",
                "auth",
                "a"));
    send(
            post("/v1/me/push-tokens"),
            token,
            Map.of("token", subscription, "platform", "ios", "kind", "webpush"))
        .andExpect(status().isNoContent());
  }

  @Test
  void communityWarnsAboutRepliesLikesAndFollowers() throws Exception {
    String ana = register("Ana"), bia = register("Bia"), caio = register("Caio");
    String anaId = id(ana), biaId = id(bia);
    String post = communityPost(ana, "Publicação da Ana", null);
    // O que a própria pessoa faz não vira aviso.
    communityPost(ana, "Complemento", post);
    auth(put("/v1/community/posts/" + post + "/like"), ana).andExpect(status().isOk());
    assertThat(alerts(ana)).isEmpty();

    String reply = communityPost(bia, "Concordo\n com você", post);
    for (String token : List.of(bia, caio))
      auth(put("/v1/community/posts/" + post + "/like"), token).andExpect(status().isOk());
    auth(put("/v1/community/users/" + anaId + "/follow"), bia).andExpect(status().isOk());
    var alerts = alerts(ana);
    assertThat(alerts)
        .extracting(a -> a.get("title").asText())
        .containsExactly(
            "Bia começou a seguir você",
            "Caio e mais 1 pessoa curtiram sua publicação",
            "Bia respondeu sua publicação");
    assertThat(alerts)
        .allSatisfy(
            a -> {
              assertThat(a.get("read").asBoolean()).isFalse();
              assertThat(a.get("id").asText().length()).isLessThanOrEqualTo(36);
            });
    assertThat(alerts.get(0).get("userId").asText()).isEqualTo(biaId);
    assertThat(alerts.get(0).has("postId")).isFalse();
    assertThat(alerts.get(2).get("subtitle").asText()).isEqualTo("Concordo com você");
    assertThat(alerts.get(2).get("postId").asText()).isEqualTo(post);
    assertThat(alerts.get(2).get("replyId").asText()).isEqualTo(reply);
    assertThat(alerts(bia)).isEmpty();

    // Lido vale só para quem recebeu, e serve para o grupo de curtidas inteiro.
    var ids = alerts.stream().map(a -> a.get("id").asText()).toList();
    send(post("/v1/me/alerts/read"), bia, Map.of("ids", ids)).andExpect(status().isNoContent());
    assertThat(alerts(ana)).allMatch(a -> !a.get("read").asBoolean());
    send(post("/v1/me/alerts/read"), ana, Map.of("ids", ids)).andExpect(status().isNoContent());
    assertThat(alerts(ana)).hasSize(3).allMatch(a -> a.get("read").asBoolean());

    // Desfez, o aviso some; refez, ele não volta como novo.
    auth(delete("/v1/community/users/" + anaId + "/follow"), bia).andExpect(status().isOk());
    assertThat(alerts(ana)).hasSize(2);
    auth(put("/v1/community/users/" + anaId + "/follow"), bia).andExpect(status().isOk());
    assertThat(alerts(ana)).hasSize(3).allMatch(a -> a.get("read").asBoolean());

    // Resposta oculta pela moderação e gente bloqueada não aparecem.
    auth(post("/v1/admin/community/posts/" + reply + "/hide"), admin)
        .andExpect(status().isNoContent());
    assertThat(alerts(ana)).hasSize(2);
    auth(post("/v1/community/users/" + biaId + "/block"), ana).andExpect(status().isNoContent());
    assertThat(alerts(ana))
        .extracting(a -> a.get("title").asText())
        .containsExactly("Caio curtiu sua publicação");

    auth(delete("/v1/me"), bia).andExpect(status().isNoContent());
    assertThat(
            count(
                "select count(*) from fionova.community_notifications"
                    + " where user_id = ? or actor_id = ?",
                biaId,
                biaId))
        .isZero();
  }

  @Test
  void communityPushIsSentOnceRespectingPreferencesAndQuietHours() throws Exception {
    jdbc.update("update fionova.community_notifications set pushed_at = now()");
    var sent = new ArrayList<Map<String, ?>>();
    var push =
        new br.com.radar.community.CommunityPush(
            communityNotifications, userRepository, devices(sent));
    String ana = register("Ana"), bia = register("Bia"), caio = register("Caio");
    String anaId = id(ana);
    String post = communityPost(ana, "Oi", null);
    communityPost(bia, "Olá!", post);
    push.run();
    assertThat(sent).as("sem aparelho").isEmpty();
    installPwa(ana);
    push.run();
    push.run();
    assertThat(sent).hasSize(1);
    assertThat(sent.getFirst().get("title")).isEqualTo("Bia respondeu sua publicação");
    assertThat(sent.getFirst().get("postId")).isEqualTo(post);

    // A primeira curtida avisa; as seguintes, na mesma publicação, ficam só na central.
    sent.clear();
    auth(put("/v1/community/posts/" + post + "/like"), bia).andExpect(status().isOk());
    push.run();
    auth(put("/v1/community/posts/" + post + "/like"), caio).andExpect(status().isOk());
    push.run();
    assertThat(sent).hasSize(1);

    // Muita coisa de uma vez: três avisos e um resumo.
    sent.clear();
    for (int i = 0; i < 5; i++) communityPost(caio, "Resposta " + i, post);
    push.run();
    assertThat(sent).hasSize(4);
    assertThat(sent.getLast().get("body")).isEqualTo("Mais 2 avisos novos para você");

    // Horário silencioso segura; ao acabar, o aviso sai.
    sent.clear();
    var local = java.time.ZonedDateTime.now(br.com.radar.content.ContentService.ZONE);
    var hour = java.time.format.DateTimeFormatter.ofPattern("HH:mm");
    var quiet =
        Map.of("from", local.minusHours(1).format(hour), "to", local.plusHours(1).format(hour));
    send(put("/v1/me/prefs"), ana, prefs("quietHours", quiet)).andExpect(status().isNoContent());
    auth(put("/v1/community/users/" + anaId + "/follow"), bia).andExpect(status().isOk());
    push.run();
    assertThat(sent).isEmpty();
    send(put("/v1/me/prefs"), ana, prefs()).andExpect(status().isNoContent());
    push.run();
    assertThat(sent).hasSize(1);

    // Desligado não envia nem acumula; app antigo, que não manda o campo, não religa.
    sent.clear();
    send(put("/v1/me/prefs"), ana, prefs("communityAlerts", false))
        .andExpect(status().isNoContent());
    send(put("/v1/me/prefs"), ana, prefs()).andExpect(status().isNoContent());
    assertThat(getJson("/v1/me/prefs", ana).get("communityAlerts").asBoolean()).isFalse();
    auth(put("/v1/community/users/" + anaId + "/follow"), caio).andExpect(status().isOk());
    push.run();
    send(put("/v1/me/prefs"), ana, prefs("communityAlerts", true))
        .andExpect(status().isNoContent());
    push.run();
    assertThat(sent).isEmpty();
    assertThat(alerts(ana).getFirst().get("title").asText())
        .isEqualTo("Caio começou a seguir você");
  }

  @Test
  void communityDebatesAnArticle() throws Exception {
    String ana = register("Ana"), bia = register("Bia");
    String debate = "/v1/community/articles/" + articleId + "/posts";
    assertThat(getJson(debate, anonymous).get("total").asInt()).isZero();
    var created =
        json.readTree(
            send(
                    post("/v1/community/posts"),
                    ana,
                    Map.of("body", "O que acharam?", "articleId", articleId))
                .andExpect(status().isCreated())
                .andReturn()
                .getResponse()
                .getContentAsString(java.nio.charset.StandardCharsets.UTF_8));
    String post = created.get("id").asText();
    var card = created.get("article");
    assertThat(card.get("id").asText()).isEqualTo(articleId);
    assertThat(card.get("title").asText()).isEqualTo("Matéria de conformidade " + articleId);
    assertThat(card.get("publisher").asText()).isEqualTo("Fonte de teste");
    assertThat(card.get("category").asText()).isEqualTo("chips");
    assertThat(Instant.parse(card.get("publishedAt").asText())).isBefore(Instant.now());

    communityPost(bia, "Gostei", post);
    String loose = communityPost(bia, "Sem matéria", null);
    assertThat(getJson("/v1/community/posts/" + loose, ana).has("article")).isFalse();
    var page = getJson(debate, bia);
    assertThat(page.get("total").asInt()).isEqualTo(1);
    assertThat(page.get("items").get(0).get("id").asText()).isEqualTo(post);
    assertThat(page.get("items").get(0).get("replyCount").asInt()).isEqualTo(1);

    for (var bad :
        List.of(
            Map.of("body", "x", "articleId", "NÃO EXISTE"),
            Map.of("body", "x", "articleId", articleId, "parentId", Long.parseLong(post)),
            Map.of("body", " ", "articleId", articleId)))
      send(post("/v1/community/posts"), bia, bad).andExpect(status().isBadRequest());
    send(post("/v1/community/posts"), bia, Map.of("body", "x", "articleId", "nao-existe"))
        .andExpect(status().isNotFound());
    auth(get("/v1/community/articles/nao-existe/posts"), bia).andExpect(status().isNotFound());

    // Bloqueio vale aqui também; se a matéria sair do ar, a publicação fica sem o cartão.
    auth(post("/v1/community/users/" + id(ana) + "/block"), bia).andExpect(status().isNoContent());
    assertThat(getJson(debate, bia).get("total").asInt()).isZero();
    auth(delete("/v1/admin/articles/" + articleId), admin).andExpect(status().isNoContent());
    assertThat(getJson("/v1/community/posts/" + post, ana).has("article")).isFalse();
  }

  void story(String id, String title, String category) throws Exception {
    publish(id);
    var article =
        (com.fasterxml.jackson.databind.node.ObjectNode)
            json.valueToTree(contentRepository.find(id));
    article.put("title", title).put("category", category);
    send(put("/v1/admin/articles/" + id), admin, article).andExpect(status().isNoContent());
  }

  @Test
  void theBriefingSharesNarrationsAndIsReadyInTheMorning() throws Exception {
    auth(get("/v1/me/briefing"), anonymous).andExpect(jsonPath("$.status").value("unavailable"));
    auth(post("/v1/me/briefing"), anonymous).andExpect(status().isForbidden());

    jdbc.update("delete from fionova.briefings");
    jdbc.update("delete from fionova.briefing_segments");
    jdbc.update("delete from fionova.articles where data->>'category' = 'espaco'");
    String[] titles = {
      "Foguete brasileiro decola amanhã",
      "Telescópio encontra planeta gelado",
      "Astronautas consertam estação orbital",
      "Satélite meteorológico perde contato",
      "Sonda chinesa pousa em Marte"
    };
    String tag = UUID.randomUUID().toString().substring(0, 8);
    for (int i = 0; i < titles.length; i++) story("espaco-" + i + "-" + tag, titles[i], "espaco");

    var writer = mock(br.com.radar.content.GeminiClient.class);
    var speech = mock(br.com.radar.content.GeminiSpeech.class);
    when(writer.configured()).thenReturn(true);
    when(speech.configured()).thenReturn(true);
    when(speech.signature()).thenReturn("voz");
    when(writer.generate(anyString(), any(), anyMap(), any()))
        .thenAnswer(
            call ->
                json.valueToTree(
                    Map.of(
                        "script",
                        ((Map<?, ?>) call.getArgument(1)).get("title")
                            + ". Um roteiro de teste com tamanho suficiente para ser aceito como"
                            + " um trecho do briefing.")));
    when(speech.speak(anyString()))
        .thenAnswer(
            call -> new br.com.radar.content.GeminiSpeech.Pcm(new byte[24_000 * 2], 24_000));
    var audio =
        br.com.radar.content.ArticleAudioTestAccess.create(
            jdbc, writer, speech, rssFetcher, Runnable::run);
    var queue = new ArrayDeque<Runnable>();
    // 9:00 em São Paulo do dia de hoje; os horários do banco usam o relógio de verdade.
    var zone = br.com.radar.content.ContentService.ZONE;
    var clock =
        java.time.Clock.fixed(
            java.time.LocalDate.now(zone).atTime(9, 0).atZone(zone).toInstant(), zone);
    var briefing =
        br.com.radar.content.BriefingTestAccess.create(
            jdbc, contentRepository, userRepository, writer, audio, queue::add, clock);

    String ana = register("Ana"), bia = register("Bia");
    String anaId = id(ana), biaId = id(bia);
    for (String token : List.of(ana, bia))
      send(
              put("/v1/me/prefs"),
              token,
              prefs("topics", List.of("espaco"), "digestTimes", List.of("09:00")))
          .andExpect(status().isNoContent());
    assertThat(briefing.status(anaId).status()).isEqualTo("none");
    var asked = briefing.request(anaId);
    assertThat(asked.status()).isEqualTo("generating");
    assertThat(asked.stories()).isEqualTo(3);
    assertThat(asked.url()).isNull();
    assertThat(queue).hasSize(5); // abertura, 3 notícias e encerramento
    briefing.request(anaId);
    assertThat(queue).as("pedir de novo não narra de novo").hasSize(5);
    while (!queue.isEmpty()) queue.poll().run();

    var ready = briefing.status(anaId);
    assertThat(ready.status()).isEqualTo("ready");
    assertThat(ready.durationSeconds()).isEqualTo(7); // 5 trechos de 1,4 s
    assertThat(ready.chapters()).hasSize(3);
    assertThat(ready.chapters().getFirst().startSeconds()).isEqualTo(1.4);
    long bytes = 44 + 5 * 24_000 * 2 * 14 / 10;
    mvc.perform(get(ready.url()))
        .andExpect(status().isOk())
        .andExpect(header().string("Content-Type", "audio/wav"))
        .andExpect(header().longValue("Content-Length", bytes));
    mvc.perform(get(ready.url()).header("Range", "bytes=0-3"))
        .andExpect(status().isPartialContent())
        .andExpect(content().string("RIFF"));
    mvc.perform(get(ready.url()).header("Range", "bytes=200000-200099"))
        .andExpect(status().isPartialContent())
        .andExpect(header().longValue("Content-Length", 100));
    mvc.perform(get("/v1/briefings/" + UUID.randomUUID() + "/audio.wav"))
        .andExpect(status().isNotFound());

    // Mesmas notícias para outra pessoa: nenhum pedido de voz a mais.
    assertThat(briefing.request(biaId).status()).isEqualTo("ready");
    assertThat(queue).isEmpty();
    verify(speech, times(5)).speak(anyString());

    // Virou Pro: a versão completa narra só o que falta.
    userRepository.setPlan(biaId, "pro", null);
    assertThat(briefing.request(biaId).stories()).isEqualTo(5);
    assertThat(queue).hasSize(2);
    while (!queue.isEmpty()) queue.poll().run();
    assertThat(briefing.status(biaId).chapters()).hasSize(5);

    // Ouviu ontem: hoje fica pronto sozinho e avisa uma vez, sem repetir as notícias de ontem.
    jdbc.update("update fionova.briefings set day = day - 1 where user_id = ?", anaId);
    installPwa(ana);
    var sent = new ArrayList<Map<String, ?>>();
    var morning =
        br.com.radar.content.BriefingTestAccess.morning(
            briefing, userRepository, devices(sent), clock);
    morning.run();
    assertThat(briefing.status(anaId).status()).isEqualTo("ready");
    assertThat(briefing.status(anaId).chapters())
        .extracting(br.com.radar.content.Briefing.Chapter::articleId)
        .hasSize(2)
        .doesNotContainAnyElementsOf(
            ready.chapters().stream()
                .map(br.com.radar.content.Briefing.Chapter::articleId)
                .toList());
    morning.run();
    assertThat(sent).hasSize(1);
    assertThat(sent.getFirst().get("open")).isEqualTo("briefing");
    assertThat(alerts(ana))
        .extracting(a -> a.get("title").asText())
        .containsExactly("Seu briefing de hoje está pronto");

    auth(delete("/v1/me"), ana).andExpect(status().isNoContent());
    assertThat(count("select count(*) from fionova.briefings where user_id = ?", anaId)).isZero();
  }

  @Test
  void aBriefingWithoutVoiceFailsInsteadOfPlayingHalf() throws Exception {
    String tag = UUID.randomUUID().toString().substring(0, 8);
    jdbc.update("delete from fionova.articles where data->>'category' = 'espaco'");
    story("espaco-a-" + tag, "Cometa cruza céu nordestino", "espaco");
    var writer = mock(br.com.radar.content.GeminiClient.class);
    var speech = mock(br.com.radar.content.GeminiSpeech.class);
    when(writer.configured()).thenReturn(true);
    when(speech.configured()).thenReturn(true);
    when(writer.generate(anyString(), any(), anyMap(), any()))
        .thenThrow(new br.com.radar.content.GeminiClient.Failure("http_503"));
    when(speech.speak(anyString()))
        .thenThrow(new br.com.radar.content.GeminiClient.Failure("tts_http_400"));
    var audio =
        br.com.radar.content.ArticleAudioTestAccess.create(
            jdbc, writer, speech, rssFetcher, Runnable::run);
    var briefing =
        br.com.radar.content.BriefingTestAccess.create(
            jdbc,
            contentRepository,
            userRepository,
            writer,
            audio,
            Runnable::run,
            java.time.Clock.systemUTC());
    String ana = register("Ana");
    send(put("/v1/me/prefs"), ana, prefs("topics", List.of("espaco")))
        .andExpect(status().isNoContent());
    assertThat(briefing.request(id(ana)).status()).isEqualTo("failed");

    // Passado o intervalo, pedir de novo tenta outra vez; sem IA de texto, narra a sinopse.
    jdbc.update(
        "update fionova.briefing_segments set updated_at = now() - interval '5 minutes'"
            + " where status = 'failed'");
    reset(speech);
    when(speech.configured()).thenReturn(true);
    when(speech.speak(anyString()))
        .thenReturn(new br.com.radar.content.GeminiSpeech.Pcm(new byte[48_000], 24_000));
    assertThat(briefing.request(id(ana)).status()).isEqualTo("ready");
    verify(speech).speak("Cometa cruza céu nordestino. Primeiro ponto");

    String bia = register("Bia");
    send(put("/v1/me/prefs"), bia, prefs("topics", List.of("dados")))
        .andExpect(status().isNoContent());
    jdbc.update("delete from fionova.articles where data->>'category' = 'dados'");
    assertThat(briefing.request(id(bia)).status()).isEqualTo("empty");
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
