package br.com.radar;

import static br.com.radar.common.PostgresStore.await;
import static org.assertj.core.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

import br.com.radar.common.PostgresStore;
import com.fasterxml.jackson.databind.*;
import java.time.*;
import java.util.*;
import org.junit.jupiter.api.*;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.*;

@SpringBootTest(
    properties = {
      "radar.security.secret=integration-test-secret-at-least-32-bytes-long",
      "radar.bootstrap.admin-email=editor@radar.test",
      "radar.bootstrap.admin-password=Admin-test-password-2026",
      "radar.admin.dashboard-emails=editor@radar.test",
      "radar.security.auth-requests-per-minute=1000",
      "spring.datasource.url=${TEST_DATABASE_URL:jdbc:postgresql://127.0.0.1:15432/fionova_test}",
      "spring.datasource.username=${TEST_DATABASE_USER:postgres}",
      "spring.datasource.password=${TEST_DATABASE_PASSWORD:}",
      "springdoc.api-docs.enabled=true",
      "radar.web.dir=target/test-web",
      // Nunca chama o Gemini de verdade nos testes, mesmo com GEMINI_API_KEY na máquina.
      "radar.translation.gemini-key="
    })
@AutoConfigureMockMvc
@org.springframework.test.context.ContextConfiguration(
    initializers = ApiIntegrationTest.LocalDatabaseGuard.class)
class ApiIntegrationTest {
  public static class LocalDatabaseGuard
      implements org.springframework.context.ApplicationContextInitializer<
          org.springframework.context.ConfigurableApplicationContext> {
    public void initialize(org.springframework.context.ConfigurableApplicationContext context) {
      String url = context.getEnvironment().getProperty("spring.datasource.url", "");
      if (!url.matches(
          "jdbc:postgresql://(?:127\\.0\\.0\\.1|localhost):[0-9]+/fionova_test(?:\\?.*)?"))
        throw new IllegalStateException(
            "Os testes só podem usar PostgreSQL local no banco fionova_test.");
    }
  }

  @org.springframework.test.context.bean.override.mockito.MockitoBean
  br.com.radar.auth.SupabaseIdentityVerifier verifier;

  @org.springframework.test.context.bean.override.mockito.MockitoBean
  br.com.radar.ingestion.RssFetcher rssFetcher;

  @Autowired br.com.radar.delivery.DeliveryQueue deliveryQueue;
  @Autowired br.com.radar.delivery.PushSender pushSender;
  @Autowired javax.sql.DataSource dataSource;
  @Autowired br.com.radar.common.JsonStore jsonStore;
  @Autowired br.com.radar.content.ContentRepository contentRepository;
  @Autowired MockMvc mvc;

  @org.springframework.beans.factory.annotation.Value(
      "${radar.audio.tts-model}/${radar.audio.voice}")
  String audioSignature;

  @Autowired ObjectMapper json;
  @Autowired PostgresStore db;
  String admin, user, other;

  @BeforeEach
  void setup() throws Exception {
    try (var connection = dataSource.getConnection()) {
      String url = connection.getMetaData().getURL();
      if (!(url.contains("//127.0.0.1:") || url.contains("//localhost:"))
          || !url.matches(".*/fionova_test(?:\\?.*)?$"))
        throw new IllegalStateException("Integração exige PostgreSQL local em banco fionova_test.");
    }
    for (String collection :
        List.of("articles", "liveEvents", "readerEvents", "imports", "sources", "outbox"))
      for (var doc : db.query(db.collection(collection))) await(doc.getReference().delete());
    // O teste de limite é isolado dos demais fluxos.
    admin =
        postJson(
                "/v1/auth/login",
                Map.of("email", "editor@radar.test", "password", "Admin-test-password-2026"),
                200)
            .get("token")
            .asText();
    user = anonymous().get("token").asText();
    other = anonymous().get("token").asText();
    // Matérias apagadas direto no banco acima não passam pelo repositório que limpa o cache.
    contentCache.invalidateAll();
  }

  @Autowired br.com.radar.content.ContentCache contentCache;
  @Autowired br.com.radar.rumors.RumorRepository rumorRepository;
  @Autowired br.com.radar.rumors.ScoopMatcher scoopMatcher;
  @Autowired br.com.radar.rumors.RumorArticles rumorArticles;
  @Autowired org.springframework.jdbc.core.JdbcTemplate jdbc;
  @Autowired br.com.radar.common.RetentionWorker retention;

  static final String SECRET = "integration-test-secret-at-least-32-bytes-long";

  String sign(
      com.nimbusds.jose.JWSAlgorithm algorithm,
      javax.crypto.SecretKey key,
      String keyId,
      com.nimbusds.jwt.JWTClaimsSet claims)
      throws Exception {
    var jwt =
        new com.nimbusds.jwt.SignedJWT(
            new com.nimbusds.jose.JWSHeader.Builder(algorithm).keyID(keyId).build(), claims);
    jwt.sign(new com.nimbusds.jose.crypto.MACSigner(key.getEncoded()));
    return jwt.serialize();
  }

  com.nimbusds.jwt.JWTClaimsSet claimsLike(String token) {
    var valid = jwtDecoder.decode(token);
    return new com.nimbusds.jwt.JWTClaimsSet.Builder()
        .issuer("radar-api")
        .subject(valid.getSubject())
        .issueTime(new java.util.Date())
        .expirationTime(java.util.Date.from(Instant.now().plusSeconds(3600)))
        .claim("sid", valid.getClaimAsString("sid"))
        .claim("roles", List.of("USER"))
        .build();
  }

  @Test
  void accessTokensAreHs512AndLegacyHs256StillWorksUntilExpiry() throws Exception {
    var header = json.readTree(Base64.getUrlDecoder().decode(user.substring(0, user.indexOf('.'))));
    assertThat(header.get("alg").asText()).isEqualTo("HS512");
    assertThat(header.get("kid").asText()).isEqualTo("v2");
    var claims = claimsLike(user);
    // Token emitido pela versão anterior (HS256 com o segredo cru) segue válido.
    String legacy =
        sign(
            com.nimbusds.jose.JWSAlgorithm.HS256,
            new javax.crypto.spec.SecretKeySpec(
                SECRET.getBytes(java.nio.charset.StandardCharsets.UTF_8), "HmacSHA256"),
            null,
            claims);
    mvc.perform(get("/v1/me").header("Authorization", "Bearer " + legacy))
        .andExpect(status().isOk());
    // Outros algoritmos, ou HS512 com a chave crua (sem a derivação), são recusados.
    String hs384 =
        sign(
            com.nimbusds.jose.JWSAlgorithm.HS384,
            new javax.crypto.spec.SecretKeySpec(
                (SECRET + SECRET).getBytes(java.nio.charset.StandardCharsets.UTF_8), "HmacSHA384"),
            null,
            claims);
    String rawHs512 =
        sign(
            com.nimbusds.jose.JWSAlgorithm.HS512,
            new javax.crypto.spec.SecretKeySpec(
                (SECRET + SECRET).getBytes(java.nio.charset.StandardCharsets.UTF_8), "HmacSHA512"),
            "v2",
            claims);
    String none = new com.nimbusds.jwt.PlainJWT(claims).serialize();
    for (String token : List.of(hs384, rawHs512, none, "nao-e-um-jwt"))
      mvc.perform(get("/v1/me").header("Authorization", "Bearer " + token))
          .andExpect(status().isUnauthorized());
  }

  String sid(String token) {
    return jwtDecoder.decode(token).getClaimAsString("sid");
  }

  @Test
  void refreshSlidesIdleExpiryButRespectsTheAbsoluteLifetime() throws Exception {
    var first = anonymous();
    var renewed =
        postJson(
            "/v1/auth/refresh", Map.of("refreshToken", first.get("refreshToken").asText()), 200);
    String expires =
        jdbc.queryForObject(
            "select data->>'expiresAt' from fionova.sessions where owner_id='' and id=?",
            String.class,
            sid(renewed.get("token").asText()));
    assertThat(Instant.parse(expires)).isAfter(Instant.now().plus(java.time.Duration.ofDays(89)));
    // Login há mais de um ano (teto padrão 365 dias): a renovação é recusada.
    jdbc.update(
        "update fionova.sessions set data = jsonb_set(data, '{startedAt}', to_jsonb(?::text))"
            + " where owner_id='' and id=?",
        Instant.now().minus(java.time.Duration.ofDays(400)).toString(),
        sid(renewed.get("token").asText()));
    postJson("/v1/auth/refresh", Map.of("refreshToken", renewed.get("refreshToken").asText()), 401);
  }

  @Test
  void rotatedAccessStopsWorkingImmediatelyDespiteTheSessionCache() throws Exception {
    var tokens = anonymous();
    String access = tokens.get("token").asText();
    id(access); // fica no cache de sessões
    postJson("/v1/auth/refresh", Map.of("refreshToken", tokens.get("refreshToken").asText()), 200);
    mvc.perform(get("/v1/me").header("Authorization", "Bearer " + access))
        .andExpect(status().isUnauthorized());
  }

  @Test
  void retentionRemovesRotatedSessionsWithTheirRefreshTokens() throws Exception {
    var tokens = anonymous();
    String oldSid = sid(tokens.get("token").asText());
    var renewed =
        postJson(
            "/v1/auth/refresh", Map.of("refreshToken", tokens.get("refreshToken").asText()), 200);
    String oldHash =
        jdbc.queryForObject(
            "select data->>'refreshHash' from fionova.sessions where owner_id='' and id=?",
            String.class,
            oldSid);
    jdbc.update(
        "update fionova.sessions set updated_at = now() - interval '2 days'"
            + " where owner_id='' and id=?",
        oldSid);
    retention.clean();
    assertThat(
            jdbc.queryForObject(
                "select count(*) from fionova.sessions where owner_id='' and id=?",
                Long.class,
                oldSid))
        .isZero();
    assertThat(
            jdbc.queryForObject(
                "select count(*) from fionova.refresh_tokens where owner_id='' and id=?",
                Long.class,
                oldHash))
        .isZero();
    postJson("/v1/auth/refresh", Map.of("refreshToken", tokens.get("refreshToken").asText()), 401);
    mvc.perform(get("/v1/me").header("Authorization", "Bearer " + renewed.get("token").asText()))
        .andExpect(status().isOk());
    postJson("/v1/auth/refresh", Map.of("refreshToken", renewed.get("refreshToken").asText()), 200);
  }

  @Test
  void discoveryExcludesArticlesFromOtherPublishersBeforePagination() throws Exception {
    publish(article("br-tech", true, "normal", 120));
    var foreign = article("foreign-tech", true, "urgent", 30);
    foreign.put(
        "sources",
        List.of(Map.of("name", "Fonte de teste", "url", "https://g1.globo.com.example.org/tech")));
    publish(foreign);
    var unrelated = article("cnn-receita", true, "urgent", 15);
    unrelated.put(
        "sources",
        List.of(
            Map.of(
                "name",
                "CNN Brasil",
                "url",
                "https://www.cnnbrasil.com.br/lifestyle/ceia-nas-redes-sociais/")));
    publish(unrelated);
    var excerpt = article("titulo-sem-texto", true, "urgent", 10);
    excerpt.put("body", " ");
    excerpt.put("summary", List.of(" ", " ", " ")); // sem texto e sem sinopse: fica fora
    contentRepository.save(
        json.convertValue(excerpt, br.com.radar.content.ContentModels.Article.class));
    mvc.perform(get("/v1/feed?limit=1").header("Authorization", "Bearer " + user))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.items.length()").value(1))
        .andExpect(jsonPath("$.items[0].id").value("br-tech"));
    mvc.perform(get("/v1/home").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.hero.id").value("br-tech"));
    mvc.perform(get("/v1/search?q=Nvidia").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.articles.length()").value(1));
    mvc.perform(get("/v1/explore").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.trending.length()").value(1));
  }

  @Test
  void articleCommentsAreVisibleToReadersAndOnlyTheAuthorCanDelete() throws Exception {
    String articleId = "comments-" + UUID.randomUUID();
    publish(article(articleId, true, "normal", 60));
    String path = "/v1/articles/" + articleId + "/comments";
    String account =
        postJson(
                "/v1/auth/register",
                Map.of(
                    "name",
                    "Leitora",
                    "email",
                    UUID.randomUUID() + "@radar.test",
                    "password",
                    "Comments-test-password"),
                201)
            .get("token")
            .asText();
    var body = json.writeValueAsBytes(Map.of("body", " Boa análise! "));
    mvc.perform(
            post(path)
                .header("Authorization", "Bearer " + user)
                .contentType(MediaType.APPLICATION_JSON)
                .content(body))
        .andExpect(status().isForbidden());
    var result =
        mvc.perform(
                post(path)
                    .header("Authorization", "Bearer " + account)
                    .contentType(MediaType.APPLICATION_JSON)
                    .content(body))
            .andExpect(status().isCreated())
            .andExpect(jsonPath("$.body").value("Boa análise!"))
            .andExpect(jsonPath("$.mine").value(true))
            .andReturn()
            .getResponse();
    String commentId = json.readTree(result.getContentAsString()).get("id").asText();
    String commentPath = path + "/" + commentId;
    mvc.perform(put(commentPath + "/like").header("Authorization", "Bearer " + other))
        .andExpect(status().isForbidden());
    for (int attempt = 0; attempt < 2; attempt++) {
      mvc.perform(put(commentPath + "/like").header("Authorization", "Bearer " + account))
          .andExpect(status().isOk())
          .andExpect(jsonPath("$.likeCount").value(1));
    }
    var reply =
        mvc.perform(
                post(path)
                    .header("Authorization", "Bearer " + account)
                    .contentType(MediaType.APPLICATION_JSON)
                    .content(
                        json.writeValueAsBytes(
                            Map.of("body", "Minha resposta", "parentId", commentId))))
            .andExpect(status().isCreated())
            .andReturn()
            .getResponse();
    String replyId = json.readTree(reply.getContentAsString()).get("id").asText();
    mvc.perform(get(path).param("parentId", commentId).header("Authorization", "Bearer " + other))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.items[0].id").value(replyId));
    mvc.perform(get(path).header("Authorization", "Bearer " + other))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.items[0].author").value("Leitora"))
        .andExpect(jsonPath("$.items[0].mine").value(false))
        .andExpect(jsonPath("$.items.length()").value(1))
        .andExpect(jsonPath("$.items[0].likeCount").value(1))
        .andExpect(jsonPath("$.items[0].liked").value(false))
        .andExpect(jsonPath("$.items[0].replyCount").value(1))
        .andExpect(jsonPath("$.items[0].authorId").doesNotExist());
    mvc.perform(delete(commentPath + "/like").header("Authorization", "Bearer " + account))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.likeCount").value(0));
    mvc.perform(delete(path + "/" + commentId).header("Authorization", "Bearer " + other))
        .andExpect(status().isNotFound());
    mvc.perform(delete(path + "/" + commentId).header("Authorization", "Bearer " + account))
        .andExpect(status().isNoContent());
    mvc.perform(get(path).header("Authorization", "Bearer " + other))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.items").isEmpty());
    mvc.perform(get(path).param("parentId", commentId).header("Authorization", "Bearer " + other))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.items").isEmpty());
  }

  @Test
  void accountCanUpdateItsOwnProfileAndRemoveItsPhoto() throws Exception {
    String account =
        postJson(
                "/v1/auth/register",
                Map.of(
                    "name",
                    "Antes",
                    "email",
                    UUID.randomUUID() + "@radar.test",
                    "password",
                    "Profile-test-password"),
                201)
            .get("token")
            .asText();
    var bytes = new java.io.ByteArrayOutputStream();
    javax.imageio.ImageIO.write(
        new java.awt.image.BufferedImage(2, 2, java.awt.image.BufferedImage.TYPE_INT_RGB),
        "png",
        bytes);
    String photo = Base64.getEncoder().encodeToString(bytes.toByteArray());
    mvc.perform(
            put("/v1/me")
                .header("Authorization", "Bearer " + account)
                .contentType(MediaType.APPLICATION_JSON)
                .content(
                    json.writeValueAsBytes(
                        Map.of("name", " Novo nome ", "bio", "Minha bio", "avatarBase64", photo))))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.name").value("Novo nome"))
        .andExpect(jsonPath("$.bio").value("Minha bio"))
        .andExpect(jsonPath("$.avatarBase64").value(photo));
    mvc.perform(get("/v1/me").header("Authorization", "Bearer " + other))
        .andExpect(jsonPath("$.avatarBase64").doesNotExist());
    mvc.perform(
            put("/v1/me")
                .header("Authorization", "Bearer " + account)
                .contentType(MediaType.APPLICATION_JSON)
                .content(
                    json.writeValueAsBytes(
                        Map.of("name", "Novo nome", "bio", "", "avatarBase64", "aW52YWxpZA=="))))
        .andExpect(status().isBadRequest());
    mvc.perform(
            put("/v1/me")
                .header("Authorization", "Bearer " + account)
                .contentType(MediaType.APPLICATION_JSON)
                .content(
                    json.writeValueAsBytes(
                        Map.of("name", "Novo nome", "bio", "", "removeAvatar", true))))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.avatarBase64").doesNotExist());
    mvc.perform(
            put("/v1/me")
                .header("Authorization", "Bearer " + other)
                .contentType(MediaType.APPLICATION_JSON)
                .content("{\"name\":\"Teste\",\"bio\":\"\"}"))
        .andExpect(status().isUnauthorized());
  }

  JsonNode anonymous() throws Exception {
    return postJson("/v1/auth/anonymous", Map.of("platform", "android"), 200);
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

  String id(String token) throws Exception {
    return json.readTree(
            mvc.perform(get("/v1/me").header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andReturn()
                .getResponse()
                .getContentAsString())
        .get("id")
        .asText();
  }

  Map<String, Object> article(String id, boolean confirmed, String urgency, int age) {
    return new LinkedHashMap<>(
        Map.ofEntries(
            Map.entry("id", id),
            Map.entry("title", "Matéria de teste sobre Nvidia " + id),
            Map.entry("summary", List.of("Primeiro ponto", "Segundo ponto", "Terceiro ponto")),
            Map.entry("body", "Texto da matéria de teste com fontes verificadas."),
            Map.entry("category", "chips"),
            Map.entry("detectedAt", Instant.now().minusSeconds(age + 60).toString()),
            Map.entry("publishedAt", Instant.now().minusSeconds(age).toString()),
            Map.entry(
                "sources",
                List.of(Map.of("name", "Fonte de teste", "url", "https://g1.globo.com"))),
            Map.entry("sourceCount", 1),
            Map.entry("firstInBrazil", true),
            Map.entry("leadMinutes", 30),
            Map.entry("urgency", urgency),
            Map.entry("confirmed", confirmed),
            Map.entry("readingMinutes", 2),
            Map.entry(
                "entities",
                List.of(
                    Map.of("type", "company", "id", "nvidia", "name", "Nvidia"),
                    Map.of("type", "person", "id", "jensen-huang", "name", "Jensen Huang"))),
            Map.entry("trendingTag", "nvidia")));
  }

  void publish(Map<String, Object> a) throws Exception {
    mvc.perform(
            put("/v1/admin/articles/" + a.get("id"))
                .header("Authorization", "Bearer " + admin)
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(a)))
        .andExpect(status().isNoContent());
  }

  @Test
  void authenticationRegistrationRefreshAndRevocation() throws Exception {
    String email = UUID.randomUUID() + "@radar.test";
    var tokens =
        postJson(
            "/v1/auth/register",
            Map.of("email", email, "name", "Ana", "password", "Senha-bem-forte-2026"),
            201);
    String original = tokens.get("token").asText();
    mvc.perform(get("/v1/me").header("Authorization", "Bearer " + original))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.name").value("Ana"));
    postJson("/v1/auth/login", Map.of("email", email, "password", "senha-incorreta"), 401);
    postJson(
        "/v1/auth/register",
        Map.of("email", email, "name", "Ana", "password", "Senha-bem-forte-2026"),
        409);
    var refreshed =
        postJson(
            "/v1/auth/refresh", Map.of("refreshToken", tokens.get("refreshToken").asText()), 200);
    // Repetir a troca (resposta perdida, app suspenso) devolve o mesmo sucessor, sem nova sessão.
    var replay =
        postJson(
            "/v1/auth/refresh", Map.of("refreshToken", tokens.get("refreshToken").asText()), 200);
    assertThat(replay.get("refreshToken").asText())
        .isEqualTo(refreshed.get("refreshToken").asText());
    mvc.perform(get("/v1/me").header("Authorization", "Bearer " + original))
        .andExpect(status().isUnauthorized());
    mvc.perform(
            post("/v1/auth/logout")
                .header("Authorization", "Bearer " + refreshed.get("token").asText()))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/me").header("Authorization", "Bearer " + refreshed.get("token").asText()))
        .andExpect(status().isUnauthorized());
    postJson(
        "/v1/auth/refresh", Map.of("refreshToken", refreshed.get("refreshToken").asText()), 401);
    // Depois de sair, nem o token anterior traz a sessão de volta.
    postJson("/v1/auth/refresh", Map.of("refreshToken", tokens.get("refreshToken").asText()), 401);
  }

  @Test
  void securityAndValidation() throws Exception {
    mvc.perform(get("/v1/feed"))
        .andExpect(status().isUnauthorized())
        .andExpect(jsonPath("$.error.code").value("unauthorized"));
    mvc.perform(get("/v1/me").header("Authorization", "Bearer forged.token.value"))
        .andExpect(status().isUnauthorized());
    mvc.perform(
            put("/v1/admin/articles/nope")
                .header("Authorization", "Bearer " + user)
                .contentType(MediaType.APPLICATION_JSON)
                .content("{}"))
        .andExpect(status().isForbidden());
    postJson("/v1/auth/anonymous", Map.of("platform", "invalid"), 400);
    postJson("/v1/auth/register", Map.of("email", "bad", "password", "short", "name", ""), 400);
    var a = article("invalid", true, "urgent", 10);
    a.put("summary", List.of("apenas um"));
    mvc.perform(
            put("/v1/admin/articles/invalid")
                .header("Authorization", "Bearer " + admin)
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(a)))
        .andExpect(status().isBadRequest());
    var nullEntity = article("null-entity", true, "normal", 10);
    nullEntity.put("entities", java.util.Arrays.asList((Object) null));
    mvc.perform(
            put("/v1/admin/articles/null-entity")
                .header("Authorization", "Bearer " + admin)
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(nullEntity)))
        .andExpect(status().isBadRequest());
    mvc.perform(post("/v1/me").header("Authorization", "Bearer " + user))
        .andExpect(status().isMethodNotAllowed());
    mvc.perform(
            put("/v1/me/prefs")
                .header("Authorization", "Bearer " + user)
                .contentType(MediaType.TEXT_PLAIN)
                .content("invalid"))
        .andExpect(status().isUnsupportedMediaType());
    mvc.perform(get("/v1/feed?limit=101").header("Authorization", "Bearer " + user))
        .andExpect(status().isBadRequest());
    mvc.perform(get("/v1/feed?cursor=invalid").header("Authorization", "Bearer " + user))
        .andExpect(status().isBadRequest());
    mvc.perform(get("/v1/feed?filter=invalid").header("Authorization", "Bearer " + user))
        .andExpect(status().isBadRequest());
    mvc.perform(get("/v1/articles/missing").header("Authorization", "Bearer " + user))
        .andExpect(status().isNotFound());
    mvc.perform(get("/v1/home").header("Authorization", "Bearer " + user))
        .andExpect(status().isOk());
    mvc.perform(get("/actuator/health")).andExpect(status().isOk());
    mvc.perform(get("/v3/api-docs")).andExpect(status().isOk());
  }

  @Test
  void contentPaginationFiltersAndDiscovery() throws Exception {
    publish(article("first", true, "urgent", 60));
    publish(article("second", true, "normal", 120));
    publish(article("rumor", false, "normal", 180));
    var page =
        json.readTree(
            mvc.perform(get("/v1/feed?limit=1").header("Authorization", "Bearer " + user))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.items[0].id").value("first"))
                .andReturn()
                .getResponse()
                .getContentAsString());
    mvc.perform(
            get("/v1/feed")
                .param("limit", "1")
                .param("cursor", page.get("nextCursor").asText())
                .header("Authorization", "Bearer " + user))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.items[0].id").value("second"))
        .andExpect(jsonPath("$.nextCursor").doesNotExist());
    mvc.perform(get("/v1/feed?rumors=true").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.items.length()").value(3));
    mvc.perform(get("/v1/feed?filter=urgent").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.items.length()").value(1));
    mvc.perform(get("/v1/feed?filter=following").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.items.length()").value(0));
    mvc.perform(put("/v1/me/following/nvidia").header("Authorization", "Bearer " + user))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/feed?filter=following").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.items.length()").value(2));
    mvc.perform(
            get("/v1/feed/new-count")
                .param("since", Instant.now().minusSeconds(600).toString())
                .header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.count").value(2));
    mvc.perform(get("/v1/home").header("Authorization", "Bearer " + user))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.hero.id").value("first"))
        .andExpect(jsonPath("$.trending.perDay.length()").value(7));
    mvc.perform(get("/v1/topics/chips?company=Nvidia").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.feed.items.length()").value(2));
    mvc.perform(get("/v1/search?q=Nvidia").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.articles.length()").value(2))
        .andExpect(jsonPath("$.entity.id").value("nvidia"));
    mvc.perform(get("/v1/search?q=%25").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.articles.length()").value(0));
    mvc.perform(
            get("/v1/articles?ids=first,missing,second").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.items.length()").value(2));
    mvc.perform(get("/v1/explore").header("Authorization", "Bearer " + user))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.topics.length()").value(13))
        .andExpect(jsonPath("$.people[0].id").value("jensen-huang"));
  }

  @Test
  void feedAndHeroShowOnlyFollowedTopics() throws Exception {
    String suffix = UUID.randomUUID().toString().substring(0, 8);
    var gamesArticle = article("topic-games-" + suffix, true, "urgent", 5);
    gamesArticle.put("category", "games");
    publish(gamesArticle);
    var iaArticle = article("topic-ia-" + suffix, true, "urgent", 1);
    iaArticle.put("category", "ia");
    publish(iaArticle);

    String reader = anonymous().get("token").asText();
    var prefs =
        new LinkedHashMap<String, Object>(
            Map.of(
                "topics",
                List.of("games"),
                "alertLevel",
                "balanced",
                "digestTimes",
                List.of("08:00"),
                "showRumors",
                false,
                "urgentAlerts",
                true,
                "followedEntities",
                List.of()));
    mvc.perform(
            put("/v1/me/prefs")
                .header("Authorization", "Bearer " + reader)
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(prefs)))
        .andExpect(status().isNoContent());

    for (String filter : List.of("for-you", "urgent")) {
      var page =
          json.readTree(
              mvc.perform(
                      get("/v1/feed?limit=100&filter=" + filter)
                          .header("Authorization", "Bearer " + reader))
                  .andExpect(status().isOk())
                  .andReturn()
                  .getResponse()
                  .getContentAsString());
      assertThat(page.get("items")).isNotEmpty();
      for (var item : page.get("items"))
        assertThat(item.get("category").asText()).isEqualTo("games");
    }
    mvc.perform(get("/v1/home").header("Authorization", "Bearer " + reader))
        .andExpect(jsonPath("$.hero.category").value("games"));
    // A página de um tópico continua mostrando aquele tópico.
    mvc.perform(get("/v1/topics/ia").header("Authorization", "Bearer " + reader))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.feed.items[0].category").value("ia"));

    // O app envia os tópicos seguidos (também para quem usa sem conta).
    String guest = anonymous().get("token").asText();
    mvc.perform(
            get("/v1/feed?limit=100&topics=ia,invalido").header("Authorization", "Bearer " + guest))
        .andExpect(jsonPath("$.items[0].category").value("ia"));
    mvc.perform(get("/v1/home?topics=ia").header("Authorization", "Bearer " + guest))
        .andExpect(jsonPath("$.hero.category").value("ia"));

    // Quem não segue nenhum tópico vê tudo.
    String everyone = anonymous().get("token").asText();
    var all =
        json.readTree(
            mvc.perform(get("/v1/feed?limit=100").header("Authorization", "Bearer " + everyone))
                .andReturn()
                .getResponse()
                .getContentAsString());
    var categories = new java.util.HashSet<String>();
    for (var item : all.get("items")) categories.add(item.get("category").asText());
    assertThat(categories).contains("games", "ia");
  }

  @Test
  void userIsolationPatchSemanticsStatsAndPreferences() throws Exception {
    publish(article("saved", true, "urgent", 10));
    mvc.perform(get("/v1/me/prefs").header("Authorization", "Bearer " + user))
        .andExpect(status().isNotFound());
    var prefs =
        new LinkedHashMap<String, Object>(
            Map.of(
                "topics",
                List.of("chips"),
                "alertLevel",
                "balanced",
                "digestTimes",
                List.of("08:00"),
                "showRumors",
                false,
                "urgentAlerts",
                true,
                "followedEntities",
                List.of("nvidia")));
    prefs.put("quietHours", Map.of("from", "23:00", "to", "07:00"));
    mvc.perform(
            put("/v1/me/prefs")
                .header("Authorization", "Bearer " + user)
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(prefs)))
        .andExpect(status().isNoContent());
    mvc.perform(delete("/v1/me/following/nvidia").header("Authorization", "Bearer " + user))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/me/prefs").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.followedEntities.length()").value(0));
    mvc.perform(get("/v1/feed?filter=following").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.items.length()").value(1));
    mvc.perform(
            put("/v1/me/saved/saved")
                .header("Authorization", "Bearer " + user)
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(Map.of("progress", 0.7))))
        .andExpect(status().isNoContent());
    mvc.perform(
            put("/v1/me/saved/saved")
                .header("Authorization", "Bearer " + user)
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(Map.of("archived", true))))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/me/saved").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.items[0].progress").value(0.7))
        .andExpect(jsonPath("$.items[0].archived").value(true));
    mvc.perform(get("/v1/me/saved").header("Authorization", "Bearer " + other))
        .andExpect(jsonPath("$.items.length()").value(0));
    // Arquivar não conta como leitura: só a confirmação do leitor.
    mvc.perform(get("/v1/me/stats/weekly").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.scoops").value(0))
        .andExpect(jsonPath("$.streakDays").value(0));
    mvc.perform(post("/v1/me/reads/saved").header("Authorization", "Bearer " + user))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/me/reads/saved").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.confirmed").value(false));
    mvc.perform(post("/v1/me/reads/saved/confirm").header("Authorization", "Bearer " + user))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.alreadyRead").value(false))
        .andExpect(jsonPath("$.scoop").value(true))
        .andExpect(jsonPath("$.stats.scoops").value(1));
    mvc.perform(post("/v1/me/reads/saved/confirm").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.alreadyRead").value(true))
        .andExpect(jsonPath("$.stats.scoops").value(1));
    mvc.perform(get("/v1/me/reads/saved").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.confirmed").value(true));
    mvc.perform(delete("/v1/me/saved/saved").header("Authorization", "Bearer " + other))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/me/stats/weekly").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.scoops").value(1))
        .andExpect(jsonPath("$.streakDays").value(1))
        .andExpect(jsonPath("$.avgLeadMinutes").value(30));
    mvc.perform(
            put("/v1/me/saved/saved")
                .header("Authorization", "Bearer " + user)
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(Map.of("progress", 2))))
        .andExpect(status().isBadRequest());
    publish(article("saved", true, "important", 10));
    mvc.perform(get("/v1/me/saved").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.items.length()").value(1));
    mvc.perform(delete("/v1/admin/articles/saved").header("Authorization", "Bearer " + admin))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/me/saved").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.items.length()").value(0));
  }

  @Test
  void alertsPushWaitlistAndLive() throws Exception {
    publish(article("alert", true, "urgent", 10));
    var alertBody =
        Map.of(
            "userId",
            id(user),
            "articleId",
            "alert",
            "type",
            "urgent",
            "category",
            "chips",
            "title",
            "Alerta de teste",
            "subtitle",
            "Novo conteúdo");
    String alert =
        json.readTree(
                mvc.perform(
                        post("/v1/admin/alerts")
                            .header("Authorization", "Bearer " + admin)
                            .contentType(MediaType.APPLICATION_JSON)
                            .content(json.writeValueAsBytes(alertBody)))
                    .andExpect(status().isCreated())
                    .andReturn()
                    .getResponse()
                    .getContentAsString())
            .get("id")
            .asText();
    mvc.perform(
            post("/v1/me/alerts/read")
                .header("Authorization", "Bearer " + other)
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(Map.of("ids", List.of(alert)))))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/me/alerts").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.items[0].read").value(false));
    mvc.perform(
            post("/v1/me/alerts/read")
                .header("Authorization", "Bearer " + user)
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(Map.of("ids", List.of(alert)))))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/me/alerts").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.items[0].read").value(true));
    mvc.perform(
            post("/v1/me/push-tokens")
                .header("Authorization", "Bearer " + user)
                .contentType(MediaType.APPLICATION_JSON)
                .content(
                    json.writeValueAsBytes(
                        Map.of("token", "device-test-token", "platform", "android"))))
        .andExpect(status().isNoContent());
    mvc.perform(post("/v1/waitlist/community").header("Authorization", "Bearer " + user))
        .andExpect(status().isNoContent());
    var event =
        Map.of(
            "id",
            "keynote",
            "title",
            "Keynote",
            "headline",
            "Novidades",
            "startsAt",
            Instant.now().minusSeconds(60).toString(),
            "endsAt",
            Instant.now().plusSeconds(3600).toString(),
            "updates",
            List.of(Map.of("at", Instant.now().toString(), "text", "Evento iniciado")));
    mvc.perform(
            put("/v1/admin/live/keynote")
                .header("Authorization", "Bearer " + admin)
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(event)))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/live/keynote").header("Authorization", "Bearer " + user))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.updates.length()").value(1));
    mvc.perform(delete("/v1/admin/live/keynote").header("Authorization", "Bearer " + admin))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/live/keynote").header("Authorization", "Bearer " + user))
        .andExpect(status().isNotFound());
  }

  @Autowired br.com.radar.auth.AuthService authService;
  @Autowired org.springframework.security.oauth2.jwt.JwtEncoder jwtEncoder;
  @Autowired org.springframework.security.oauth2.jwt.JwtDecoder jwtDecoder;

  @Test
  void tiedPublicationTimesDoNotDuplicateOrSkipArticles() throws Exception {
    String instant = Instant.now().minusSeconds(60).toString();
    for (String id : List.of("tie-a", "tie-b", "tie-c")) {
      var a = article(id, true, "normal", 60);
      a.put("publishedAt", instant);
      publish(a);
    }
    var seen = new ArrayList<String>();
    String cursor = null;
    do {
      var request = get("/v1/feed").param("limit", "1").header("Authorization", "Bearer " + user);
      if (cursor != null) request.param("cursor", cursor);
      var page =
          json.readTree(
              mvc.perform(request)
                  .andExpect(status().isOk())
                  .andReturn()
                  .getResponse()
                  .getContentAsString());
      for (var item : page.get("items")) seen.add(item.get("id").asText());
      cursor = page.hasNonNull("nextCursor") ? page.get("nextCursor").asText() : null;
      assertThat(seen.size()).isLessThanOrEqualTo(3);
    } while (cursor != null);
    assertThat(seen).containsExactly("tie-c", "tie-b", "tie-a");
  }

  @Test
  void concurrentRefreshRotatesOnceAndBothGetTheSameSuccessor() throws Exception {
    String refresh = anonymous().get("refreshToken").asText();
    var gate = new java.util.concurrent.CountDownLatch(1);
    try (var pool = java.util.concurrent.Executors.newFixedThreadPool(2)) {
      java.util.concurrent.Callable<String> task =
          () -> {
            gate.await();
            return authService.refresh(refresh).refreshToken();
          };
      var first = pool.submit(task);
      var second = pool.submit(task);
      gate.countDown();
      String a = first.get(10, java.util.concurrent.TimeUnit.SECONDS);
      String b = second.get(10, java.util.concurrent.TimeUnit.SECONDS);
      assertThat(a).isEqualTo(b);
      // O sucessor segue de uso único: girá-lo invalida a cadeia anterior.
      authService.refresh(a);
      assertThatThrownBy(() -> authService.refresh(refresh))
          .isInstanceOf(br.com.radar.common.ApiException.class);
    }
  }

  @Test
  void rejectsExpiredAndWrongIssuerEvenWithValidSignature() throws Exception {
    var valid = jwtDecoder.decode(user);
    for (boolean expired : List.of(true, false)) {
      Instant now = Instant.now();
      var claims =
          org.springframework.security.oauth2.jwt.JwtClaimsSet.builder()
              .issuer(expired ? "radar-api" : "wrong-issuer")
              .subject(valid.getSubject())
              .issuedAt(now.minusSeconds(7200))
              .expiresAt(expired ? now.minusSeconds(120) : now.plusSeconds(3600))
              .claim("sid", valid.getClaimAsString("sid"))
              .claim("roles", List.of("USER"))
              .build();
      String token =
          jwtEncoder
              .encode(
                  org.springframework.security.oauth2.jwt.JwtEncoderParameters.from(
                      org.springframework.security.oauth2.jwt.JwsHeader.with(
                              org.springframework.security.oauth2.jose.jws.MacAlgorithm.HS512)
                          .keyId(br.com.radar.config.TokenKeys.KEY_ID)
                          .build(),
                      claims))
              .getTokenValue();
      mvc.perform(get("/v1/me").header("Authorization", "Bearer " + token))
          .andExpect(status().isUnauthorized());
    }
  }

  @Test
  void upgradesAnonymousWithoutLosingSavedPreferences() throws Exception {
    publish(article("upgrade", true, "normal", 60));
    String original = id(user);
    mvc.perform(
            put("/v1/me/saved/upgrade")
                .header("Authorization", "Bearer " + user)
                .contentType(MediaType.APPLICATION_JSON)
                .content("{}"))
        .andExpect(status().isNoContent());
    String email = UUID.randomUUID() + "@radar.test";
    var result =
        json.readTree(
            mvc.perform(
                    post("/v1/auth/upgrade")
                        .header("Authorization", "Bearer " + user)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(
                            json.writeValueAsBytes(
                                Map.of(
                                    "email",
                                    email,
                                    "name",
                                    "Leitora",
                                    "password",
                                    "Senha-forte-para-testes"))))
                .andExpect(status().isCreated())
                .andReturn()
                .getResponse()
                .getContentAsString());
    String token = result.get("token").asText();
    assertThat(id(token)).isEqualTo(original);
    mvc.perform(get("/v1/me/saved").header("Authorization", "Bearer " + token))
        .andExpect(jsonPath("$.items[0].articleId").value("upgrade"));
  }

  @Test
  void importsAnonymousSavedWhenLoggingInToExistingAccount() throws Exception {
    String email = UUID.randomUUID() + "@radar.test";
    var registered =
        postJson(
            "/v1/auth/register",
            Map.of(
                "email", email, "name", "Conta existente", "password", "Senha-forte-para-testes"),
            201);
    publish(article("anonymous-saved", true, "normal", 60));
    mvc.perform(
            put("/v1/me/saved/anonymous-saved")
                .header("Authorization", "Bearer " + user)
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(Map.of("progress", 0.5))))
        .andExpect(status().isNoContent());
    var result =
        json.readTree(
            mvc.perform(
                    post("/v1/auth/login")
                        .header("Authorization", "Bearer " + user)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(
                            json.writeValueAsBytes(
                                Map.of("email", email, "password", "Senha-forte-para-testes"))))
                .andExpect(status().isOk())
                .andReturn()
                .getResponse()
                .getContentAsString());
    assertThat(id(result.get("token").asText())).isEqualTo(id(registered.get("token").asText()));
    mvc.perform(
            get("/v1/me/saved").header("Authorization", "Bearer " + result.get("token").asText()))
        .andExpect(jsonPath("$.items[0].progress").value(0.5));
  }

  @Test
  void passwordRecoveryIsSingleUseAndRevokesSessions() throws Exception {
    String email = UUID.randomUUID() + "@radar.test";
    var registered =
        postJson(
            "/v1/auth/register",
            Map.of("email", email, "name", "Ana", "password", "Senha-forte-para-testes"),
            201);
    mvc.perform(
            post("/v1/auth/forgot-password")
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(Map.of("email", email))))
        .andExpect(status().isAccepted())
        .andExpect(content().string(""));
    mvc.perform(
            post("/v1/auth/forgot-password")
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(Map.of("email", "unknown-" + email))))
        .andExpect(status().isAccepted())
        .andExpect(content().string(""));
    var messages = db.query(db.collection("outbox").whereEqualTo("to", email));
    assertThat(messages).hasSize(1);
    var matcher =
        java.util.regex.Pattern.compile("token=([A-Za-z0-9_-]+)")
            .matcher(messages.getFirst().getString("body"));
    assertThat(matcher.find()).isTrue();
    String reset = matcher.group(1);
    mvc.perform(
            post("/v1/auth/reset-password")
                .contentType(MediaType.APPLICATION_JSON)
                .content(
                    json.writeValueAsBytes(
                        Map.of("token", reset, "password", "Minha-nova-senha-forte"))))
        .andExpect(status().isNoContent());
    mvc.perform(
            post("/v1/auth/reset-password")
                .contentType(MediaType.APPLICATION_JSON)
                .content(
                    json.writeValueAsBytes(
                        Map.of("token", reset, "password", "Outra-nova-senha-forte"))))
        .andExpect(status().isBadRequest());
    mvc.perform(get("/v1/me").header("Authorization", "Bearer " + registered.get("token").asText()))
        .andExpect(status().isUnauthorized());
    postJson(
        "/v1/auth/refresh", Map.of("refreshToken", registered.get("refreshToken").asText()), 401);
    postJson("/v1/auth/login", Map.of("email", email, "password", "Senha-forte-para-testes"), 401);
    postJson("/v1/auth/login", Map.of("email", email, "password", "Minha-nova-senha-forte"), 200);
  }

  @Test
  void verifiedGoogleIdentityUpgradesAnonymousAndEmailCollisionRequiresExplicitLink()
      throws Exception {
    String email = UUID.randomUUID() + "@radar.test", uid = UUID.randomUUID().toString();
    var token = new br.com.radar.auth.SupabaseIdentityVerifier.Identity(uid, email, "Google User");
    org.mockito.Mockito.when(verifier.verify("verified-google-token")).thenReturn(token);
    String original = id(user);
    var result =
        json.readTree(
            mvc.perform(
                    post("/v1/auth/supabase")
                        .header("Authorization", "Bearer " + user)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(
                            json.writeValueAsBytes(Map.of("accessToken", "verified-google-token"))))
                .andExpect(status().isOk())
                .andReturn()
                .getResponse()
                .getContentAsString());
    assertThat(id(result.get("token").asText())).isEqualTo(original);
    org.mockito.Mockito.when(verifier.verify("verified-google-token"))
        .thenThrow(br.com.radar.common.ApiException.unauthorized());
    mvc.perform(
            post("/v1/auth/supabase")
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(Map.of("accessToken", "verified-google-token"))))
        .andExpect(status().isUnauthorized());
  }

  @Test
  void pushOwnershipCannotBeDeletedByPreviousAccount() throws Exception {
    String installation = "fid-" + UUID.randomUUID();
    var body =
        json.writeValueAsBytes(Map.of("token", installation, "platform", "android", "kind", "fid"));
    mvc.perform(
            post("/v1/me/push-tokens")
                .header("Authorization", "Bearer " + user)
                .contentType(MediaType.APPLICATION_JSON)
                .content(body))
        .andExpect(status().isNoContent());
    mvc.perform(
            post("/v1/me/push-tokens")
                .header("Authorization", "Bearer " + other)
                .contentType(MediaType.APPLICATION_JSON)
                .content(body))
        .andExpect(status().isNoContent());
    mvc.perform(
            delete("/v1/me/push-tokens")
                .header("Authorization", "Bearer " + user)
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(Map.of("token", installation))))
        .andExpect(status().isNoContent());
    assertThat(
            db.get(db.doc("pushTokens", br.com.radar.common.PostgresStore.hash(installation)))
                .getString("userId"))
        .isEqualTo(id(other));
  }

  @Test
  void webPushAnnouncesNewArticlesAndForgetsDeadSubscriptions() throws Exception {
    // Sem as chaves o app recebe a chave vazia e não oferece as notificações.
    mvc.perform(get("/v1/push/web-key").header("Authorization", "Bearer " + user))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.publicKey").value(""));
    var prefs =
        Map.of(
            "topics",
            List.of("chips"),
            "alertLevel",
            "balanced",
            "digestTimes",
            List.of(),
            "showRumors",
            false,
            "urgentAlerts",
            true,
            "followedEntities",
            List.of());
    mvc.perform(
            put("/v1/me/prefs")
                .header("Authorization", "Bearer " + user)
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(prefs)))
        .andExpect(status().isNoContent());

    // Endereço que não é servidor de push de navegador nunca é guardado.
    for (String bad : List.of("{\"endpoint\":\"https://interno.test/x\"}", "nao-e-json", "null"))
      registerWebPush(bad, 400);
    String token =
        json.writeValueAsString(
            Map.of(
                "endpoint",
                "https://web.push.apple.com/" + UUID.randomUUID(),
                "p256dh",
                "p",
                "auth",
                "a"));
    registerWebPush(token, 204);
    var device = db.doc("pushTokens", br.com.radar.common.PostgresStore.hash(token));

    var sent = new ArrayList<Map<String, ?>>();
    var result =
        new java.util.concurrent.atomic.AtomicReference<>(
            br.com.radar.delivery.WebPushClient.Result.SENT);
    var client =
        new br.com.radar.delivery.WebPushClient(json, "", "", "") {
          @Override
          public boolean configured() {
            return true;
          }

          @Override
          public Result send(Subscription to, Map<String, ?> message) {
            // O banco pode ter aparelhos deixados por outras classes de teste.
            if (!token.contains(to.endpoint())) return Result.SENT;
            sent.add(message);
            return result.get();
          }
        };
    var news =
        new br.com.radar.delivery.WebPushNews(
            db, jsonStore, contentRepository, userRepository, client);

    publish(article("push-antiga", true, "normal", 120));
    news.run();
    assertThat(sent).as("a primeira rodada só memoriza o feed").isEmpty();
    publish(article("push-nova", true, "normal", 5));
    news.run();
    news.run();
    assertThat(sent).hasSize(1);
    assertThat(sent.getFirst().get("articleId")).isEqualTo("push-nova");

    result.set(br.com.radar.delivery.WebPushClient.Result.GONE);
    publish(article("push-outra", true, "normal", 1));
    news.run();
    assertThat(db.get(device).exists()).isFalse();
  }

  @Autowired br.com.radar.user.UserRepository userRepository;

  void registerWebPush(String token, int status) throws Exception {
    mvc.perform(
            post("/v1/me/push-tokens")
                .header("Authorization", "Bearer " + user)
                .contentType(MediaType.APPLICATION_JSON)
                .content(
                    json.writeValueAsBytes(
                        Map.of("token", token, "platform", "ios", "kind", "webpush"))))
        .andExpect(status().is(status));
  }

  @Test
  void foreignArticleKeepsTheOriginalAndOnlyItsTextCanBeTranslated() throws Exception {
    var foreign = article("gringa", true, "normal", 5);
    foreign.put("title", "As maiores historias de seguranca");
    foreign.put(
        "sources", List.of(Map.of("name", "9to5Mac", "url", "https://9to5mac.com/2026/12/31/x/")));
    publish(foreign);
    contentRepository.repairTranslation(
        "gringa",
        new br.com.radar.content.ContentModels.Original("The biggest security stories", "Intro."),
        "As maiores histórias de segurança");
    mvc.perform(get("/v1/articles/gringa").header("Authorization", "Bearer " + user))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.title").value("As maiores histórias de segurança"))
        .andExpect(jsonPath("$.original.title").value("The biggest security stories"))
        .andExpect(jsonPath("$.original.synopsis").value("Intro."));

    publish(article("nacional", true, "normal", 5));
    byte[] text = json.writeValueAsBytes(Map.of("language", "pt", "paragraphs", List.of("Text")));
    for (var expected : Map.of("nacional", 400, "gringa", 503).entrySet()) // sem chave da IA
    mvc.perform(
              post("/v1/articles/" + expected.getKey() + "/text-translation")
                  .header("Authorization", "Bearer " + user)
                  .contentType(MediaType.APPLICATION_JSON)
                  .content(text))
          .andExpect(status().is(expected.getValue()));
    mvc.perform(
            post("/v1/articles/gringa/text-translation")
                .contentType(MediaType.APPLICATION_JSON)
                .content(text))
        .andExpect(status().isUnauthorized());
  }

  @Test
  void googleNewsCleanupRemovesOnlyOffTopicImports() {
    String suffix = UUID.randomUUID().toString().substring(0, 8);
    java.util.function.BiConsumer<String, String> imported =
        (id, title) -> {
          var a = article(id, true, "normal", 30);
          a.put("title", title);
          a.put("summary", List.of("Resumo sem termos do tema.", " ", " "));
          a.put("category", "games");
          contentRepository.save(
              json.convertValue(a, br.com.radar.content.ContentModels.Article.class));
          await(
              db.doc("imports", "test-" + id)
                  .set(
                      Map.of(
                          "articleId",
                          id,
                          "sourceId",
                          "gnews-games",
                          "url",
                          "https://g1.globo.com/" + id)));
        };
    String off = "gn-off-" + suffix, on = "gn-on-" + suffix, manual = "gn-manual-" + suffix;
    imported.accept(off, "Expectativa de vida dos brasileiros chega a quase 77 anos");
    imported.accept(on, "Nintendo anuncia novo console");
    var other = article(manual, true, "normal", 30);
    other.put("title", "Expectativa de vida sobe no país");
    contentRepository.save(
        json.convertValue(other, br.com.radar.content.ContentModels.Article.class));

    var cleanup = new br.com.radar.ingestion.GoogleNewsCleanup(db, contentRepository);
    assertThat(cleanup.clean()).isGreaterThanOrEqualTo(1);
    assertThat(db.get(db.doc("articles", off)).exists()).isFalse();
    assertThat(db.get(db.doc("articles", on)).exists()).isTrue();
    assertThat(db.get(db.doc("articles", manual)).exists()).isTrue(); // sem registro gnews
    assertThat(db.get(db.doc("imports", "test-" + off)).exists()).isTrue();
    assertThat(cleanup.clean()).isZero();
  }

  @Test
  void aiNewsOffTopicLeavesTheFeedWithoutBeingDeleted() {
    String suffix = UUID.randomUUID().toString().substring(0, 8);
    String off = "rss-off-" + suffix, on = "rss-on-" + suffix, tech = "rss-tech-" + suffix;
    for (String id : List.of(off, on, tech)) {
      var a = article(id, true, "normal", 1);
      a.put("title", id + " iPhone");
      a.put("category", "ia");
      contentRepository.save(
          json.convertValue(a, br.com.radar.content.ContentModels.Article.class));
    }
    var relevance = org.mockito.Mockito.mock(br.com.radar.ingestion.AiRelevance.class);
    org.mockito.Mockito.when(relevance.enabled()).thenReturn(true);
    org.mockito.Mockito.when(relevance.judge(org.mockito.ArgumentMatchers.anyList()))
        .thenAnswer(
            call -> {
              List<br.com.radar.ingestion.AiRelevance.Item> items = call.getArgument(0);
              return java.util.Optional.of(
                  items.stream()
                      .map(
                          i ->
                              i.title().startsWith(off)
                                  ? br.com.radar.ingestion.AiRelevance.Verdict.OFF
                                  : i.title().startsWith(tech)
                                      ? br.com.radar.ingestion.AiRelevance.Verdict.TECH
                                      : br.com.radar.ingestion.AiRelevance.Verdict.AI)
                      .toList());
            });
    var backfill = new br.com.radar.ingestion.AiRelevanceBackfill(contentRepository, relevance);
    assertThat(backfill.review()).isEqualTo(1);

    var visible =
        contentRepository.since(Instant.now().minus(Duration.ofDays(2)), 2000).stream()
            .map(br.com.radar.content.ContentModels.Article::id)
            .toList();
    assertThat(visible).contains(on, tech).doesNotContain(off);
    assertThat(contentRepository.find(off).id()).isEqualTo(off); // quem salvou ainda abre
    assertThat(contentRepository.find(tech).category()).isEqualTo("gadgets");
    assertThat(backfill.review()).isZero(); // cada matéria é avaliada uma vez
  }

  @Test
  void offTopicG1StoriesLeaveTheFeedInAnyTopic() {
    String suffix = UUID.randomUUID().toString().substring(0, 8);
    String off = "rss-g1off-" + suffix, on = "rss-g1on-" + suffix, other = "rss-other-" + suffix;
    for (String id : List.of(off, on, other)) {
      var a = article(id, true, "normal", 1);
      a.put("title", id + " foguete");
      a.put("category", "espaco");
      a.put(
          "sources",
          List.of(
              Map.of(
                  "name",
                  "g1",
                  "url",
                  (id.equals(other) ? "https://agenciabrasil.ebc.com.br/" : "https://g1.globo.com/")
                      + id)));
      contentRepository.save(
          json.convertValue(a, br.com.radar.content.ContentModels.Article.class));
    }
    var relevance = org.mockito.Mockito.mock(br.com.radar.ingestion.AiRelevance.class);
    org.mockito.Mockito.when(relevance.enabled()).thenReturn(true);
    org.mockito.Mockito.when(relevance.judge(org.mockito.ArgumentMatchers.anyList()))
        .thenReturn(java.util.Optional.empty());
    org.mockito.Mockito.when(relevance.judgeTech(org.mockito.ArgumentMatchers.anyList()))
        .thenAnswer(
            call -> {
              List<br.com.radar.ingestion.AiRelevance.Item> items = call.getArgument(0);
              assertThat(items).noneMatch(i -> i.title().startsWith(other));
              return java.util.Optional.of(
                  items.stream()
                      .map(
                          i ->
                              i.title().startsWith(off)
                                  ? br.com.radar.ingestion.AiRelevance.Verdict.OFF
                                  : br.com.radar.ingestion.AiRelevance.Verdict.TECH)
                      .toList());
            });
    var backfill = new br.com.radar.ingestion.AiRelevanceBackfill(contentRepository, relevance);
    assertThat(backfill.review()).isEqualTo(1);
    var visible =
        contentRepository.since(Instant.now().minus(Duration.ofDays(2)), 2000).stream()
            .map(br.com.radar.content.ContentModels.Article::id)
            .toList();
    assertThat(visible).contains(on, other).doesNotContain(off);
    assertThat(contentRepository.find(on).category()).isEqualTo("espaco");
    assertThat(backfill.review()).isZero();
  }

  @Test
  void importedStoriesGetTheirVideoOnce() throws Exception {
    String suffix = UUID.randomUUID().toString().substring(0, 8);
    String with = "rss-video-" + suffix, without = "rss-novideo-" + suffix;
    var fetcher = org.mockito.Mockito.mock(br.com.radar.ingestion.RssFetcher.class);
    org.mockito.Mockito.when(fetcher.page(org.mockito.ArgumentMatchers.anyString()))
        .thenReturn(new br.com.radar.ingestion.RssFetcher.Page("", List.of(), Map.of(), null));
    var found =
        new br.com.radar.ingestion.ArticleVideos.Found(
            new br.com.radar.content.ContentModels.Video(
                "youtube",
                "uA8JlZrGUe4",
                "https://www.youtube.com/watch?v=uA8JlZrGUe4",
                null,
                null),
            null);
    var confirmed =
        new br.com.radar.content.ContentModels.Video(
            "youtube", found.video().id(), found.video().url(), "Lei dos chips", "CNN Brasil");
    for (String id : List.of(with, without)) {
      var a = article(id, true, "normal", 1);
      String url = "https://www.cnnbrasil.com.br/" + id;
      a.put("sources", List.of(Map.of("name", "CNN Brasil", "url", url)));
      contentRepository.save(
          json.convertValue(a, br.com.radar.content.ContentModels.Article.class));
      if (id.equals(with))
        org.mockito.Mockito.when(fetcher.page(url))
            .thenReturn(new br.com.radar.ingestion.RssFetcher.Page("", List.of(), Map.of(), found));
    }
    var youtube = org.mockito.Mockito.mock(br.com.radar.ingestion.YouTubeVideos.class);
    var backfill = new br.com.radar.ingestion.VideoBackfill(contentRepository, fetcher, youtube);
    // YouTube fora do ar: nada é marcado como visto.
    org.mockito.Mockito.when(youtube.confirm(found)).thenThrow(new java.io.IOException("fora"));
    for (int i = 0; i < 20; i++) backfill.search();
    assertThat(contentRepository.find(with).video()).isNull();

    org.mockito.Mockito.doReturn(java.util.Optional.of(confirmed)).when(youtube).confirm(found);
    for (int i = 0; i < 20; i++) backfill.search();
    assertThat(contentRepository.find(with).video()).isEqualTo(confirmed);
    assertThat(contentRepository.find(without).video()).isNull();
    assertThat(contentRepository.videoBacklog(1000, Duration.ofDays(7)))
        .noneMatch(a -> a.id().equals(with) || a.id().equals(without));
    mvc.perform(
            get("/v1/articles/" + with)
                .header("Authorization", "Bearer " + anonymous().get("token").asText()))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.video.provider").value("youtube"))
        .andExpect(jsonPath("$.video.id").value("uA8JlZrGUe4"))
        .andExpect(jsonPath("$.video.channel").value("CNN Brasil"));
  }

  @Test
  void collectsBlueskyWithoutXAndSkipsWhatIsAlreadyKnown() {
    String now = Instant.now().minus(Duration.ofMinutes(10)).toString();
    String key = "3" + UUID.randomUUID().toString().replace("-", "").substring(0, 12);
    String leak = "Leak: Microsoft plans the Xbox " + key + " handheld with Ryzen chip and OLED";
    var author = new br.com.radar.rumors.XClient.Author("d", "tomwarren.co.uk", "Tom", true, null);
    java.util.function.BiFunction<String, String, br.com.radar.rumors.XClient.Post> post =
        (id, text) ->
            new br.com.radar.rumors.XClient.Post(
                "at://did:plc:abc/app.bsky.feed.post/" + id,
                text,
                Instant.parse(now),
                "en",
                author,
                5,
                0,
                0,
                0,
                List.of(),
                "https://bsky.app/profile/tomwarren.co.uk/post/" + id);
    var bluesky = org.mockito.Mockito.mock(br.com.radar.rumors.BlueskyClient.class);
    org.mockito.Mockito.when(
            bluesky.posts(
                org.mockito.ArgumentMatchers.anyString(), org.mockito.ArgumentMatchers.anyInt()))
        .thenReturn(List.of(post.apply(key, leak), post.apply(key + "b", "Playing Xbox tonight")));
    var x = org.mockito.Mockito.mock(br.com.radar.rumors.XClient.class);
    var photos = org.mockito.Mockito.mock(br.com.radar.rumors.PhotoTranscriber.class);
    var collector =
        new br.com.radar.rumors.RumorCollector(
            x, bluesky, rumorRepository, rumorArticles, photos, db, "", "", 50, 50, true, "a.com");
    var first = collector.run();
    assertThat(first.saved()).isEqualTo(1);
    assertThat(first.rejected()).isEqualTo(1);
    assertThat(first.errors()).containsExactly("not_configured");
    assertThat(collector.run().saved()).isZero();
    String id =
        br.com.radar.rumors.RumorRepository.blueskyId("at://did:plc:abc/app.bsky.feed.post/" + key);
    assertThat(contentRepository.find(id).possibleScoop()).isTrue();

    // A mesma notícia pelo X, depois: não repete no feed.
    org.mockito.Mockito.when(x.configured()).thenReturn(true);
    String tweet = String.valueOf(System.nanoTime());
    org.mockito.Mockito.when(
            x.search(
                org.mockito.ArgumentMatchers.anyString(),
                org.mockito.ArgumentMatchers.any(),
                org.mockito.ArgumentMatchers.anyInt()))
        .thenReturn(
            new br.com.radar.rumors.XClient.SearchResult(
                List.of(
                    new br.com.radar.rumors.XClient.Post(
                        tweet,
                        leak,
                        Instant.parse(now),
                        "en",
                        new br.com.radar.rumors.XClient.Author("1", "tomwarren", "Tom", true, null),
                        500,
                        0,
                        0,
                        0,
                        List.of(),
                        "https://x.com/tomwarren/status/" + tweet)),
                null));
    assertThat(collector.run().saved()).isZero();
    assertThat(rumorRepository.exists(br.com.radar.rumors.RumorRepository.id(tweet))).isFalse();
    rumorArticles.remove(id);
    await(db.doc("rumors", id).delete());
  }

  @Test
  void rumorFromBlueskyShowsInTheFeedWithItsSource() throws Exception {
    String key = "3" + UUID.randomUUID().toString().replace("-", "").substring(0, 12);
    String id =
        br.com.radar.rumors.RumorRepository.blueskyId("at://did:plc:abc/app.bsky.feed.post/" + key);
    String url = "https://bsky.app/profile/tomwarren.co.uk/post/" + key;
    String text = "Microsoft is planning a new Xbox handheld, sources say";
    var posted = Instant.now().minus(Duration.ofMinutes(5));
    var data = new LinkedHashMap<String, Object>();
    data.put("text", text);
    data.put("url", url);
    data.put("author", Map.of("username", "tomwarren.co.uk", "name", "Tom Warren"));
    data.put("postedAt", posted);
    data.put("category", "games");
    data.put("status", "rumor");
    rumorRepository.save(id, data);
    rumorArticles.publish(id, text, url, "tomwarren.co.uk", null, "games", posted, null, "");
    mvc.perform(get("/v1/feed?limit=50").header("Authorization", "Bearer " + user))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.items[?(@.id == '" + id + "')].possibleScoop").value(true));
    mvc.perform(get("/v1/articles/" + id).header("Authorization", "Bearer " + user))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.sources[0].name").value("@tomwarren.co.uk no Bluesky"));
    mvc.perform(get("/v1/rumors/" + id).header("Authorization", "Bearer " + user))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.author.url").value("https://bsky.app/profile/tomwarren.co.uk"));
    mvc.perform(
            post("/v1/admin/rumors/" + id + "/discard").header("Authorization", "Bearer " + admin))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/articles/" + id).header("Authorization", "Bearer " + user))
        .andExpect(status().isNotFound());
  }

  @Test
  void rumorFromXBecomesAScoopWhenALaterArticleConfirmsIt() throws Exception {
    for (var doc : db.query(db.collection("rumors"))) await(doc.getReference().delete());
    String tweet = String.valueOf(System.nanoTime());
    String rumorId = br.com.radar.rumors.RumorRepository.id(tweet);
    String text = "Exclusive: Nvidia is set to launch the RTX 6090 in March, sources say";
    var keys = br.com.radar.rumors.RumorFilter.keys(text);
    var data = new LinkedHashMap<String, Object>();
    data.put("tweetId", tweet);
    data.put("text", text);
    data.put("url", "https://x.com/leaker/status/" + tweet);
    data.put(
        "author", Map.of("id", "1", "username", "leaker", "name", "Leaker", "verified", false));
    data.put("authorKey", "leaker");
    data.put("postedAt", Instant.now().minus(Duration.ofDays(3)));
    data.put("category", "chips");
    data.put("confidence", 70);
    data.put("signals", List.of("fontes"));
    data.put("watchedSource", true);
    data.put("likes", 900L);
    data.put("reposts", 40L);
    data.put("keys", keys.keys());
    data.put("anchors", keys.anchors());
    data.put("status", "rumor");
    rumorRepository.save(rumorId, data);
    rumorArticles.publish(
        rumorId,
        text + " https://t.co/abc",
        "https://x.com/leaker/status/" + tweet,
        "leaker",
        null,
        "chips",
        Instant.now().minus(Duration.ofDays(3)),
        null,
        "\n\nNa foto do post: Slide da Nvidia\n\nTexto na foto:\nRTX 6090 48GB");
    var feed =
        json.readTree(
            mvc.perform(get("/v1/feed?limit=50").header("Authorization", "Bearer " + user))
                .andExpect(status().isOk())
                .andReturn()
                .getResponse()
                .getContentAsString());
    var inFeed = new ArrayList<JsonNode>();
    feed.get("items")
        .forEach(
            n -> {
              if (n.get("id").asText().equals(rumorId)) inFeed.add(n);
            });
    assertThat(inFeed).hasSize(1);
    assertThat(inFeed.getFirst().get("possibleScoop").asBoolean()).isTrue();
    assertThat(inFeed.getFirst().get("title").asText()).isEqualTo(text);
    assertThat(inFeed.getFirst().get("firstInBrazil").asBoolean()).isFalse();
    assertThat(inFeed.getFirst().get("body").asText()).endsWith("Texto na foto:\nRTX 6090 48GB");
    String stale = br.com.radar.rumors.RumorRepository.id(tweet + "1");
    var old = new LinkedHashMap<>(data);
    old.put("postedAt", Instant.now().minus(Duration.ofDays(200)));
    rumorRepository.save(stale, old);

    var list =
        json.readTree(
            mvc.perform(get("/v1/rumors?status=rumor").header("Authorization", "Bearer " + user))
                .andExpect(status().isOk())
                .andReturn()
                .getResponse()
                .getContentAsString());
    assertThat(list.get("items")).extracting(n -> n.get("id").asText()).contains(rumorId);

    var unrelated = article("rumor-other", true, "normal", 3600);
    unrelated.put("title", "Nvidia anuncia resultado trimestral");
    publish(unrelated);
    var confirming = article("rumor-confirm", true, "normal", 1800);
    confirming.put("title", "Nvidia apresenta a RTX 6090, nova placa de vídeo");
    publish(confirming);

    var stats = scoopMatcher.run();
    assertThat(stats.scoops()).isEqualTo(1);
    assertThat(stats.expired()).isEqualTo(1);

    var scoop =
        json.readTree(
            mvc.perform(get("/v1/rumors/" + rumorId).header("Authorization", "Bearer " + user))
                .andExpect(status().isOk())
                .andReturn()
                .getResponse()
                .getContentAsString());
    assertThat(scoop.get("status").asText()).isEqualTo("furo");
    assertThat(scoop.at("/confirmation/articleId").asText()).isEqualTo("rumor-confirm");
    assertThat(scoop.get("leadMinutes").asLong()).isGreaterThan(60L * 24 * 2);
    var scoopArticle =
        json.readTree(
            mvc.perform(get("/v1/articles/" + rumorId).header("Authorization", "Bearer " + user))
                .andExpect(status().isOk())
                .andReturn()
                .getResponse()
                .getContentAsString());
    assertThat(scoopArticle.get("possibleScoop").asBoolean()).isFalse();
    assertThat(scoopArticle.get("firstInBrazil").asBoolean()).isTrue();
    assertThat(scoopArticle.get("leadMinutes").asLong()).isGreaterThan(60L * 24 * 2);

    var furos =
        json.readTree(
            mvc.perform(get("/v1/rumors?status=furo").header("Authorization", "Bearer " + user))
                .andExpect(status().isOk())
                .andReturn()
                .getResponse()
                .getContentAsString());
    assertThat(furos.get("items")).hasSize(1);
    var sources =
        json.readTree(
            mvc.perform(
                    get("/v1/rumors/sources?minRumors=1").header("Authorization", "Bearer " + user))
                .andExpect(status().isOk())
                .andReturn()
                .getResponse()
                .getContentAsString());
    assertThat(sources.at("/items/0/author/username").asText()).isEqualTo("leaker");
    assertThat(sources.at("/items/0/scoops").asInt()).isEqualTo(1);

    mvc.perform(
            post("/v1/admin/rumors/" + rumorId + "/discard")
                .header("Authorization", "Bearer " + user))
        .andExpect(status().isForbidden());
    mvc.perform(
            post("/v1/admin/rumors/" + rumorId + "/discard")
                .header("Authorization", "Bearer " + admin))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/rumors/" + rumorId).header("Authorization", "Bearer " + user))
        .andExpect(status().isNotFound());
    mvc.perform(get("/v1/articles/" + rumorId).header("Authorization", "Bearer " + user))
        .andExpect(status().isNotFound());
    mvc.perform(get("/v1/rumors")).andExpect(status().isUnauthorized());
  }

  @Test
  void bigTechsFiltersFindTheCompanyInEveryTopicAndTranslationNeedsNoAccount() throws Exception {
    publish(article("nvidia-em-chips", true, "normal", 60));
    var bank = article("banco-sem-empresa", true, "normal", 30);
    bank.put("title", "Itaú anuncia novo presidente e cita a Nvidia");
    bank.put("category", "bigtech");
    bank.put("entities", List.of());
    publish(bank);
    var foreign = article("materia-de-fora", true, "normal", 20);
    foreign.put("category", "bigtech");
    foreign.put("entities", List.of());
    foreign.put(
        "sources",
        List.of(Map.of("name", "TechCrunch", "url", "https://techcrunch.com/2026/12/23/x/")));
    publish(foreign);

    // Marcar empresas em matéria antiga preserva o resto e pode repetir.
    for (int i = 0; i < 2; i++)
      contentRepository.addCompanies(
          "banco-sem-empresa",
          br.com.radar.content.Companies.in("Itaú anuncia novo presidente e cita a Nvidia"));
    mvc.perform(get("/v1/topics/bigtech").header("Authorization", "Bearer " + user))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.companies[0]").value("Nvidia"))
        .andExpect(jsonPath("$.companies[1]").value("Itaú"))
        .andExpect(jsonPath("$.feed.items.length()").value(2));
    mvc.perform(get("/v1/topics/bigtech?company=Nvidia").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.feed.items.length()").value(2))
        .andExpect(jsonPath("$.feed.items[0].id").value("banco-sem-empresa"))
        .andExpect(jsonPath("$.feed.items[0].entities.length()").value(2))
        .andExpect(jsonPath("$.feed.items[1].id").value("nvidia-em-chips"));
    mvc.perform(
            get("/v1/topics/bigtech")
                .param("company", "Itaú")
                .header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.feed.items.length()").value(1));

    // Matéria que já está em português volta sem depender da IA nem de conta.
    mvc.perform(
            get("/v1/articles/headline-translations?ids=banco-sem-empresa&language=pt")
                .header("Authorization", "Bearer " + user))
        .andExpect(status().isOk());
    mvc.perform(get("/v1/articles/headline-translations?ids=banco-sem-empresa&language=pt"))
        .andExpect(status().isUnauthorized());
  }

  @Test
  void rssImportsAreDeduplicatedAndRequireEditorialConfirmation() throws Exception {
    var entry = new com.rometools.rome.feed.synd.SyndEntryImpl();
    entry.setTitle("Novidade via RSS");
    entry.setLink("https://g1.globo.com/news?id=1&utm_source=feed");
    entry.setPublishedDate(new java.util.Date());
    var description = new com.rometools.rome.feed.synd.SyndContentImpl();
    description.setValue("Resumo da fonte");
    entry.setDescription(description);
    var content = new com.rometools.rome.feed.synd.SyndContentImpl();
    content.setValue("<p>Primeiro parágrafo &amp; detalhes.</p><p>Segundo parágrafo.</p>");
    entry.setContents(List.of(content));
    org.mockito.Mockito.when(rssFetcher.fetch("https://example.org/feed.xml"))
        .thenReturn(List.of(entry));
    // O RssFetcher é um mock: sem isso, page() e pageText() devolvem null e quebram a sinopse e a
    // capa durante a coleta.
    org.mockito.Mockito.when(rssFetcher.page(org.mockito.ArgumentMatchers.anyString()))
        .thenReturn(new br.com.radar.ingestion.RssFetcher.Page("", List.of(), Map.of(), null));
    org.mockito.Mockito.when(rssFetcher.pageText(org.mockito.ArgumentMatchers.anyString()))
        .thenReturn("");
    mvc.perform(
            put("/v1/admin/sources/test-feed")
                .header("Authorization", "Bearer " + admin)
                .contentType(MediaType.APPLICATION_JSON)
                .content(
                    json.writeValueAsBytes(
                        Map.of(
                            "name",
                            "Fonte de teste",
                            "url",
                            "https://example.org/feed.xml",
                            "category",
                            "programacao"))))
        .andExpect(status().isNoContent());
    mvc.perform(
            post("/v1/admin/sources/test-feed/collect").header("Authorization", "Bearer " + admin))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.imported").value(1));
    mvc.perform(
            post("/v1/admin/sources/test-feed/collect").header("Authorization", "Bearer " + admin))
        .andExpect(jsonPath("$.imported").value(0));
    mvc.perform(get("/v1/feed").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.items.length()").value(0));
    mvc.perform(get("/v1/feed?rumors=true").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.items.length()").value(0));
    mvc.perform(
            put("/v1/admin/sources/test-feed")
                .header("Authorization", "Bearer " + admin)
                .contentType(MediaType.APPLICATION_JSON)
                .content(
                    json.writeValueAsBytes(
                        Map.of(
                            "name",
                            "Fonte de teste",
                            "url",
                            "https://example.org/feed.xml",
                            "category",
                            "programacao",
                            "allowFullText",
                            true))))
        .andExpect(status().isNoContent());
    mvc.perform(
            post("/v1/admin/sources/test-feed/collect").header("Authorization", "Bearer " + admin))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.imported").value(0));
    mvc.perform(get("/v1/feed?rumors=true").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.items[0].confirmed").value(false))
        .andExpect(jsonPath("$.items[0].sources[0].url").value("https://g1.globo.com/news?id=1"))
        .andExpect(
            jsonPath("$.items[0].body")
                .value("Primeiro parágrafo & detalhes.\n\nSegundo parágrafo."));
  }

  @Test
  void smtpFailureRetriesAndSuccessfulAcceptanceClearsSecretBody() {
    // Evitar processar os emails de outros cenários; nenhum provedor real é chamado.
    for (var job : db.query(db.collection("outbox")))
      await(job.getReference().update("state", "failed"));
    var mail = org.mockito.Mockito.mock(org.springframework.mail.javamail.JavaMailSender.class);
    org.mockito.Mockito.doThrow(new org.springframework.mail.MailSendException("offline"))
        .when(mail)
        .send(org.mockito.ArgumentMatchers.any(org.springframework.mail.SimpleMailMessage.class));
    String id = "smtp-test-" + UUID.randomUUID();
    db.transaction(
        tx -> {
          deliveryQueue.email(tx, id, "recipient@example.org", "Teste", "secret-test-body");
          return null;
        });
    var worker =
        new br.com.radar.delivery.DeliveryWorker(
            db,
            deliveryQueue,
            mail,
            pushSender,
            jsonStore,
            new br.com.radar.delivery.ResendClient(json, ""),
            "test@example.org");
    worker.run();
    var ref = db.doc("outbox", id);
    assertThat(db.get(ref).getString("state")).isEqualTo("pending");
    assertThat(db.get(ref).getLong("attempts")).isEqualTo(1L);
    org.mockito.Mockito.reset(mail);
    await(
        ref.update(
            "availableAt", br.com.radar.common.PostgresStore.time(Instant.now().minusSeconds(1))));
    worker.run();
    assertThat(db.get(ref).getString("state")).isEqualTo("sent");
    assertThat(db.get(ref).getString("body")).isNull();
    assertThat(db.get(ref).getLong("attempts")).isEqualTo(2L);
  }

  @Test
  void verifiedSocialIdentityLinksToExistingEmailAccount() throws Exception {
    String email = UUID.randomUUID() + "@radar.test";
    var registered =
        postJson(
            "/v1/auth/register",
            Map.of("email", email, "name", "Ana", "password", "Senha-forte-para-testes"),
            201);
    String account = registered.get("token").asText();
    var identity =
        new br.com.radar.auth.SupabaseIdentityVerifier.Identity(
            UUID.randomUUID().toString(), email, "Ana");
    org.mockito.Mockito.when(verifier.verify("apple-verified")).thenReturn(identity);
    var first = postJson("/v1/auth/supabase", Map.of("accessToken", "apple-verified"), 200);
    assertThat(id(first.get("token").asText())).isEqualTo(id(account));
    mvc.perform(
            post("/v1/auth/link/supabase")
                .header("Authorization", "Bearer " + account)
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(Map.of("accessToken", "apple-verified"))))
        .andExpect(status().isNoContent());
    var result = postJson("/v1/auth/supabase", Map.of("accessToken", "apple-verified"), 200);
    assertThat(id(result.get("token").asText())).isEqualTo(id(account));
  }

  @Test
  void concurrentRefreshOnPostgresIsIdempotent() throws Exception {
    var account =
        postJson(
            "/v1/auth/register",
            Map.of(
                "email", UUID.randomUUID() + "@radar.test", "name", "Ana", "password", "Senha123"),
            201);
    String refresh = account.get("refreshToken").asText();
    try (var pool = java.util.concurrent.Executors.newFixedThreadPool(2)) {
      var start = new java.util.concurrent.CountDownLatch(1);
      java.util.concurrent.Callable<Integer> attempt =
          () -> {
            start.await();
            return mvc.perform(
                    post("/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsBytes(Map.of("refreshToken", refresh))))
                .andReturn()
                .getResponse()
                .getStatus();
          };
      var first = pool.submit(attempt);
      var second = pool.submit(attempt);
      start.countDown();
      assertThat(java.util.List.of(first.get(), second.get())).containsExactly(200, 200);
    }
  }

  @Test
  void transactionsRollbackAndDataSchemaIsPrivate() throws Exception {
    String id = "rollback-" + UUID.randomUUID();
    assertThatThrownBy(
            () ->
                db.transaction(
                    tx -> {
                      tx.create(db.doc("system", id), Map.of("value", 1));
                      throw new IllegalStateException("rollback");
                    }))
        .isInstanceOf(IllegalStateException.class);
    assertThat(db.get(db.doc("system", id)).exists()).isFalse();
    try (var connection = dataSource.getConnection();
        var statement = connection.createStatement()) {
      try (var rows =
          statement.executeQuery(
              "select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='fionova' and c.relkind='r' and c.relname<>'flyway_schema_history' and not c.relrowsecurity")) {
        rows.next();
        assertThat(rows.getInt(1)).isZero();
      }
      try (var rows =
          statement.executeQuery(
              "select count(*) from pg_namespace n, lateral aclexplode(n.nspacl) a where n.nspname='fionova' and a.grantee=0 and a.privilege_type='USAGE'")) {
        rows.next();
        assertThat(rows.getInt(1)).isZero();
      }
    }
  }

  @Test
  void emptyDatabaseHasSuccessfulEmptyHomeAndFeed() throws Exception {
    mvc.perform(get("/v1/home").header("Authorization", "Bearer " + user))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.hero").doesNotExist());
    mvc.perform(get("/v1/feed").header("Authorization", "Bearer " + user))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.items").isEmpty());
  }

  @Test
  void migratedSocialOnlyAccountCanSetPasswordThroughVerifiedRecoveryEmail() throws Exception {
    String email = UUID.randomUUID() + "@radar.test";
    var identity =
        new br.com.radar.auth.SupabaseIdentityVerifier.Identity(
            "supabase:" + UUID.randomUUID(), email, "Ana");
    org.mockito.Mockito.when(verifier.verify("social-only-token")).thenReturn(identity);
    var account = postJson("/v1/auth/supabase", Map.of("accessToken", "social-only-token"), 200);
    String userId = id(account.get("token").asText());
    postJson("/v1/auth/login", Map.of("email", email, "password", "Senha123"), 401);
    mvc.perform(
            post("/v1/auth/forgot-password")
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(Map.of("email", email))))
        .andExpect(status().isAccepted());
    var messages = db.query(db.collection("outbox").whereEqualTo("to", email));
    assertThat(messages).hasSize(1);
    var matcher =
        java.util.regex.Pattern.compile("token=([A-Za-z0-9_-]+)")
            .matcher(messages.getFirst().getString("body"));
    assertThat(matcher.find()).isTrue();
    mvc.perform(
            post("/v1/auth/reset-password")
                .contentType(MediaType.APPLICATION_JSON)
                .content(
                    json.writeValueAsBytes(
                        Map.of("token", matcher.group(1), "password", "Senha123"))))
        .andExpect(status().isNoContent());
    var signedIn = postJson("/v1/auth/login", Map.of("email", email, "password", "Senha123"), 200);
    assertThat(id(signedIn.get("token").asText())).isEqualTo(userId);
  }

  @Test
  void oldExpensivePasswordHashStillLogsInAndIsRehashedCheaper() throws Exception {
    String email = "custo-" + UUID.randomUUID().toString().substring(0, 8) + "@radar.test";
    postJson(
        "/v1/auth/register",
        Map.of("email", email, "name", "Ana", "password", "Senha-bem-forte-2026"),
        201);
    String id =
        db.get(db.doc("emails", br.com.radar.common.PostgresStore.hash(email))).getString("userId");
    var ref = db.doc("users", id);
    assertThat(db.get(ref).getString("passwordHash")).startsWith("$2a$10$");
    String old =
        new org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder(12)
            .encode("Senha-bem-forte-2026");
    br.com.radar.common.PostgresStore.await(ref.update("passwordHash", old));

    postJson("/v1/auth/login", Map.of("email", email, "password", "Senha-bem-forte-2026"), 200);
    assertThat(db.get(ref).getString("passwordHash")).startsWith("$2a$10$");
    postJson("/v1/auth/login", Map.of("email", email, "password", "Senha-bem-forte-2026"), 200);
    postJson("/v1/auth/login", Map.of("email", email, "password", "errada-Senha-2026"), 401);
  }

  @Test
  void adminDashboardShowsMetricsAndWaitlistOnlyToAdmins() throws Exception {
    String email = "fila-" + UUID.randomUUID().toString().substring(0, 8) + "@radar.test";
    postJson("/v1/waitlist", Map.of("email", email), 201);

    mvc.perform(get("/v1/admin/metrics")).andExpect(status().isUnauthorized());
    mvc.perform(get("/v1/admin/metrics").header("Authorization", "Bearer " + user))
        .andExpect(status().isForbidden());
    mvc.perform(get("/v1/admin/waitlist").header("Authorization", "Bearer " + user))
        .andExpect(status().isForbidden());

    var metrics =
        json.readTree(
            mvc.perform(get("/v1/admin/metrics").header("Authorization", "Bearer " + admin))
                .andExpect(status().isOk())
                .andReturn()
                .getResponse()
                .getContentAsString());
    assertThat(metrics.at("/users/total").asLong()).isGreaterThanOrEqualTo(2);
    assertThat(metrics.at("/users/admins").asLong()).isGreaterThanOrEqualTo(1);
    assertThat(metrics.at("/articles/total").isNumber()).isTrue();
    assertThat(metrics.at("/waitlist/taken").asLong()).isGreaterThanOrEqualTo(1);
    assertThat(metrics.at("/users/platforms").isArray()).isTrue();
    assertThat(metrics.at("/users").has("anonymous")).isFalse();

    // Aparelhos sem login (usuário provisório) não entram na contagem do painel.
    anonymous();
    var after =
        json.readTree(
            mvc.perform(get("/v1/admin/metrics").header("Authorization", "Bearer " + admin))
                .andExpect(status().isOk())
                .andReturn()
                .getResponse()
                .getContentAsString());
    assertThat(after.at("/users/total").asLong()).isEqualTo(metrics.at("/users/total").asLong());
    assertThat(after.at("/users/new24h").asLong()).isEqualTo(metrics.at("/users/new24h").asLong());

    var page =
        json.readTree(
            mvc.perform(
                    get("/v1/admin/waitlist")
                        .param("q", email.substring(0, 13))
                        .header("Authorization", "Bearer " + admin))
                .andExpect(status().isOk())
                .andReturn()
                .getResponse()
                .getContentAsString());
    assertThat(page.get("entries")).hasSize(1);
    var entry = page.get("entries").get(0);
    assertThat(entry.get("email").asText()).isEqualTo(email);
    assertThat(entry.get("position").asLong()).isPositive();
    assertThat(entry.get("claimed").asBoolean()).isFalse();
    assertThat(entry.get("joinedAt").asText()).isNotBlank();

    // O painel mora em outro site: login e rotas do painel aceitam outras origens; o resto não.
    mvc.perform(
            options("/v1/admin/metrics")
                .header("Origin", "https://painel.example")
                .header("Access-Control-Request-Method", "GET")
                .header("Access-Control-Request-Headers", "authorization"))
        .andExpect(status().isOk())
        .andExpect(header().string("Access-Control-Allow-Origin", "https://painel.example"));
    mvc.perform(
            options("/v1/auth/login")
                .header("Origin", "https://painel.example")
                .header("Access-Control-Request-Method", "POST")
                .header("Access-Control-Request-Headers", "content-type"))
        .andExpect(status().isOk());
    mvc.perform(
            options("/v1/feed")
                .header("Origin", "https://painel.example")
                .header("Access-Control-Request-Method", "GET"))
        .andExpect(status().isForbidden());
  }

  @Test
  void adminSeesSignedInEmailsUntilTheyLogOut() throws Exception {
    String email = "logada-" + UUID.randomUUID().toString().substring(0, 8) + "@radar.test";
    postJson(
        "/v1/auth/register",
        Map.of("email", email, "name", "Bia", "password", "Senha-bem-forte-2026"),
        201);
    var phone =
        postJson("/v1/auth/login", Map.of("email", email, "password", "Senha-bem-forte-2026"), 200);
    postJson("/v1/auth/login", Map.of("email", email, "password", "Senha-bem-forte-2026"), 200);

    mvc.perform(get("/v1/admin/sessions")).andExpect(status().isUnauthorized());
    mvc.perform(get("/v1/admin/sessions").header("Authorization", "Bearer " + user))
        .andExpect(status().isForbidden());

    var page = signedIn(email);
    assertThat(page.get("entries")).hasSize(1);
    var entry = page.get("entries").get(0);
    assertThat(entry.get("email").asText()).isEqualTo(email);
    assertThat(entry.get("name").asText()).isEqualTo("Bia");
    // Cadastro e dois logins: três aparelhos com sessão.
    assertThat(entry.get("sessions").asLong()).isEqualTo(3);
    assertThat(entry.get("admin").asBoolean()).isFalse();
    assertThat(entry.get("lastSeenAt").asText()).isNotBlank();
    assertThat(entry.get("signedInAt").asText()).isNotBlank();
    assertThat(signedIn("").get("accounts").asLong()).isGreaterThanOrEqualTo(1);

    // Sair de um aparelho tira só aquela sessão.
    mvc.perform(
            post("/v1/auth/logout")
                .header("Authorization", "Bearer " + phone.get("token").asText()))
        .andExpect(status().isNoContent());
    assertThat(signedIn(email).at("/entries/0/sessions").asLong()).isEqualTo(2);

    // Trocar a senha invalida as sessões emitidas antes: a conta sai da lista.
    String id =
        db.get(db.doc("emails", br.com.radar.common.PostgresStore.hash(email))).getString("userId");
    br.com.radar.common.PostgresStore.await(db.doc("users", id).update("authVersion", 99));
    assertThat(signedIn(email).get("entries")).isEmpty();

    // Contas sem email (aparelho antes do login) nunca aparecem.
    anonymous();
    for (var e : signedIn("").get("entries")) assertThat(e.get("email").asText()).contains("@");

    mvc.perform(
            options("/v1/admin/sessions")
                .header("Origin", "https://painel.example")
                .header("Access-Control-Request-Method", "GET")
                .header("Access-Control-Request-Headers", "authorization"))
        .andExpect(status().isOk())
        .andExpect(header().string("Access-Control-Allow-Origin", "https://painel.example"));
  }

  @Test
  void adminSeesReadingStreaks() throws Exception {
    String email = "seq-" + UUID.randomUUID().toString().substring(0, 8) + "@radar.test";
    postJson(
        "/v1/auth/register",
        Map.of("email", email, "name", "Leitora", "password", "Senha-bem-forte-2026"),
        201);
    String id =
        db.get(db.doc("emails", br.com.radar.common.PostgresStore.hash(email))).getString("userId");
    var today = java.time.LocalDate.now(br.com.radar.content.ContentService.ZONE);
    // 400 dias seguidos até ontem (mais longa que qualquer outra do banco de testes) e um buraco.
    var days = db.doc("users", id).collection("readingDays");
    for (int i = 1; i <= 400; i++)
      br.com.radar.common.PostgresStore.await(
          days.document(today.minusDays(i).toString())
              .set(
                  Map.of(
                      "day",
                      today.minusDays(i).toString(),
                      "count",
                      2L,
                      "scoops",
                      0L,
                      "leadTotal",
                      0L)));
    br.com.radar.common.PostgresStore.await(
        days.document(today.minusDays(402).toString())
            .set(
                Map.of(
                    "day",
                    today.minusDays(402).toString(),
                    "count",
                    1L,
                    "scoops",
                    0L,
                    "leadTotal",
                    0L)));

    mvc.perform(get("/v1/admin/streaks").header("Authorization", "Bearer " + user))
        .andExpect(status().isForbidden());
    var page =
        json.readTree(
            mvc.perform(get("/v1/admin/streaks").header("Authorization", "Bearer " + admin))
                .andExpect(status().isOk())
                .andReturn()
                .getResponse()
                .getContentAsString());
    var top = page.at("/top/0");
    assertThat(top.get("email").asText()).isEqualTo(email);
    assertThat(top.get("days").asLong()).isEqualTo(400);
    assertThat(top.get("readToday").asBoolean()).isFalse();
    assertThat(page.get("longestActive").asLong()).isEqualTo(400);
    assertThat(page.get("record").asLong()).isGreaterThanOrEqualTo(400);
    assertThat(page.get("atRisk").asLong()).isGreaterThanOrEqualTo(1);
    assertThat(page.get("days")).hasSize(14);
    assertThat(page.get("buckets")).hasSize(6);
    assertThat(page.at("/days/12/readers").asLong()).isGreaterThanOrEqualTo(1);
  }

  @Test
  void iphoneWidgetReadsTheStreakOfTheRegisteredDevice() throws Exception {
    String email = "widget-" + UUID.randomUUID().toString().substring(0, 8) + "@radar.test";
    String token =
        postJson(
                "/v1/auth/register",
                Map.of("email", email, "name", "Leitor", "password", "Senha-bem-forte-2026"),
                201)
            .get("token")
            .asText();
    String id =
        db.get(db.doc("emails", br.com.radar.common.PostgresStore.hash(email))).getString("userId");
    var today = java.time.LocalDate.now(br.com.radar.content.ContentService.ZONE);
    var days = db.doc("users", id).collection("readingDays");
    for (int i = 0; i < 3; i++)
      br.com.radar.common.PostgresStore.await(
          days.document(today.minusDays(i).toString())
              .set(
                  Map.of(
                      "day",
                      today.minusDays(i).toString(),
                      "count",
                      1L,
                      "scoops",
                      0L,
                      "leadTotal",
                      0L)));
    String device = UUID.randomUUID().toString().toUpperCase();

    // Aparelho ainda não registrado: o widget mostra "abra o app".
    mvc.perform(get("/v1/widget/streak").header("X-Widget-Device", device))
        .andExpect(status().isNotFound());
    mvc.perform(get("/v1/widget/streak").header("X-Widget-Device", "nao-e-uuid"))
        .andExpect(status().isBadRequest());
    mvc.perform(
            post("/v1/me/widget-device")
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(Map.of("deviceId", device))))
        .andExpect(status().isUnauthorized());
    mvc.perform(
            post("/v1/me/widget-device")
                .header("Authorization", "Bearer " + token)
                .contentType(MediaType.APPLICATION_JSON)
                .content(json.writeValueAsBytes(Map.of("deviceId", device))))
        .andExpect(status().isNoContent());

    mvc.perform(get("/v1/widget/streak").header("X-Widget-Device", device.toLowerCase()))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.streakDays").value(3))
        .andExpect(jsonPath("$.readToday").value(true))
        .andExpect(jsonPath("$.day").value(today.toString()))
        .andExpect(jsonPath("$.perDay.length()").value(7));

    // Excluir a conta tira o aparelho junto.
    mvc.perform(delete("/v1/me").header("Authorization", "Bearer " + token))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/widget/streak").header("X-Widget-Device", device))
        .andExpect(status().isNotFound());
  }

  private JsonNode signedIn(String q) throws Exception {
    return json.readTree(
        mvc.perform(
                get("/v1/admin/sessions").param("q", q).header("Authorization", "Bearer " + admin))
            .andExpect(status().isOk())
            .andReturn()
            .getResponse()
            .getContentAsString());
  }

  @Test
  void audioNewsIsGeneratedOnceAndServedPubliclyWithRanges() throws Exception {
    var a = article("audio-" + UUID.randomUUID().toString().substring(0, 8), true, "normal", 5);
    a.put("body", "A Nvidia anunciou uma fábrica no Brasil.\n\nO investimento é de 2 bilhões.");
    publish(a);
    String id = (String) a.get("id");
    // Sem chave do Gemini nos testes: o app recebe "unavailable" e esconde o player.
    mvc.perform(post("/v1/articles/" + id + "/audio").header("Authorization", "Bearer " + user))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.status").value("unavailable"));
    mvc.perform(get("/m/" + id + "/audio.wav")).andExpect(status().isNotFound());

    var writer = org.mockito.Mockito.mock(br.com.radar.content.GeminiClient.class);
    var speech = org.mockito.Mockito.mock(br.com.radar.content.GeminiSpeech.class);
    org.mockito.Mockito.when(writer.configured()).thenReturn(true);
    org.mockito.Mockito.when(speech.configured()).thenReturn(true);
    org.mockito.Mockito.when(speech.signature()).thenReturn(audioSignature);
    // O roteiro devolve o texto recebido (narração integral, sem resumir).
    org.mockito.Mockito.when(
            writer.generate(
                org.mockito.ArgumentMatchers.anyString(),
                org.mockito.ArgumentMatchers.any(),
                org.mockito.ArgumentMatchers.anyMap(),
                org.mockito.ArgumentMatchers.any()))
        .thenAnswer(
            call ->
                json.valueToTree(
                    Map.of(
                        "script",
                        ((Map<?, ?>) call.getArgument(1)).get("text")
                            + "\n\nVocê ouviu esta notícia no NewsHertz.")));
    org.mockito.Mockito.when(speech.speak(org.mockito.ArgumentMatchers.anyString()))
        .thenReturn(new br.com.radar.content.GeminiSpeech.Pcm(new byte[24_000 * 2], 24_000));
    var jdbc = new org.springframework.jdbc.core.JdbcTemplate(dataSource);
    var audio =
        br.com.radar.content.ArticleAudioTestAccess.create(
            jdbc, writer, speech, rssFetcher, Runnable::run);
    var stored = contentRepository.find(id);

    // Só a sinopse/trecho curto e a página do veículo fora do ar: não narra a sinopse.
    assertThat(audio.request(stored).status()).isEqualTo("generating");
    assertThat(audio.status(stored).status()).isEqualTo("no_text");
    // Texto de outra página (não fala do título): recusado.
    assertThat(audio.request(stored, "Receita de bolo de cenoura com cobertura. ".repeat(20)))
        .extracting(br.com.radar.content.ArticleAudio.Status::status)
        .isEqualTo("generating");
    assertThat(audio.status(stored).status()).isEqualTo("no_text");
    org.mockito.Mockito.verify(speech, org.mockito.Mockito.never())
        .speak(org.mockito.ArgumentMatchers.anyString());

    // O texto completo que o app leu no site do veículo vira a narração inteira.
    String fullText =
        ("A Nvidia confirmou a nova fábrica da matéria de teste no Brasil, com fontes"
                + " verificadas e investimento bilionário. ")
            .repeat(6);
    assertThat(audio.request(stored, fullText).status()).isEqualTo("generating");
    var ready = audio.status(stored);
    assertThat(ready.status()).isEqualTo("ready");
    assertThat(ready.durationSeconds()).isEqualTo(1); // 1 bloco de 1 s + pausa
    var input = org.mockito.ArgumentCaptor.forClass(Object.class);
    org.mockito.Mockito.verify(writer)
        .generate(
            org.mockito.ArgumentMatchers.anyString(),
            input.capture(),
            org.mockito.ArgumentMatchers.anyMap(),
            org.mockito.ArgumentMatchers.any());
    assertThat((Map<Object, Object>) input.getValue()).containsEntry("text", fullText.strip());
    assertThat((Map<Object, Object>) input.getValue()).doesNotContainKey("summary");
    assertThat(audio.request(stored).status()).isEqualTo("ready"); // não gera de novo

    mvc.perform(get("/v1/articles/" + id + "/audio").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.status").value("ready"))
        .andExpect(jsonPath("$.url").value(ready.url()))
        .andExpect(jsonPath("$.durationSeconds").value(1));
    mvc.perform(get(ready.url()))
        .andExpect(status().isOk())
        .andExpect(header().string("Content-Type", "audio/wav"))
        .andExpect(header().string("Cache-Control", org.hamcrest.Matchers.containsString("public")))
        .andExpect(header().longValue("Content-Length", 44 + 24_000 * 2 + 12_000));
    mvc.perform(get("/m/" + id + "/audio.wav").header("Range", "bytes=0-3"))
        .andExpect(status().isPartialContent())
        .andExpect(content().string("RIFF"));

    // Narrada uma vez só: mudou o texto da matéria, o áudio continua o mesmo.
    a.put("body", "A Nvidia anunciou outra fábrica no Brasil.\n\nO texto da matéria mudou.");
    publish(a);
    var changed = contentRepository.find(id);
    assertThat(changed.body()).contains("mudou");
    assertThat(audio.request(changed).url()).isEqualTo(ready.url());
    mvc.perform(get(ready.url())).andExpect(status().isOk());
    org.mockito.Mockito.verify(speech, org.mockito.Mockito.times(1))
        .speak(org.mockito.ArgumentMatchers.anyString());

    // Na playlist, o áudio pronto toca sem gastar a cota outra vez.
    String person = anonymous().get("token").asText();
    mvc.perform(get("/v1/me/playlist").header("Authorization", "Bearer " + person))
        .andExpect(jsonPath("$.items").isEmpty());
    for (int i = 0; i < 2; i++)
      mvc.perform(put("/v1/me/playlist/" + id).header("Authorization", "Bearer " + person))
          .andExpect(status().isOk())
          .andExpect(jsonPath("$.status").value("ready"))
          .andExpect(jsonPath("$.url").value(ready.url()));
    mvc.perform(get("/v1/me/playlist").header("Authorization", "Bearer " + person))
        .andExpect(jsonPath("$.items.length()").value(1))
        .andExpect(jsonPath("$.items[0].articleId").value(id))
        .andExpect(jsonPath("$.items[0].audio.status").value("ready"))
        .andExpect(jsonPath("$.items[0].audio.url").value(ready.url()))
        .andExpect(jsonPath("$.items[0].audio.durationSeconds").value(1));
    // Quem entra numa conta leva a playlist que montou antes do login.
    String email = UUID.randomUUID() + "@radar.test";
    postJson(
        "/v1/auth/register",
        Map.of("email", email, "name", "Ana", "password", "Senha-bem-forte-2026"),
        201);
    String account =
        json.readTree(
                mvc.perform(
                        post("/v1/auth/login")
                            .header("Authorization", "Bearer " + person)
                            .contentType("application/json")
                            .content(
                                json.writeValueAsBytes(
                                    Map.of("email", email, "password", "Senha-bem-forte-2026"))))
                    .andExpect(status().isOk())
                    .andReturn()
                    .getResponse()
                    .getContentAsString())
            .get("token")
            .asText();
    mvc.perform(get("/v1/me/playlist").header("Authorization", "Bearer " + account))
        .andExpect(jsonPath("$.items[0].articleId").value(id));
    // A playlist é de cada pessoa.
    mvc.perform(get("/v1/me/playlist").header("Authorization", "Bearer " + user))
        .andExpect(jsonPath("$.items[?(@.articleId == '" + id + "')]").isEmpty());
    mvc.perform(delete("/v1/me/playlist/" + id).header("Authorization", "Bearer " + person))
        .andExpect(status().isNoContent());
    mvc.perform(get("/v1/me/playlist").header("Authorization", "Bearer " + person))
        .andExpect(jsonPath("$.items").isEmpty());
    mvc.perform(get(ready.url())).andExpect(status().isOk());
    mvc.perform(get("/v1/me/playlist")).andExpect(status().isUnauthorized());
  }

  @Test
  void aFailedNarrationDoesNotSpendTheDailyQuota() throws Exception {
    var a = article("audio-" + UUID.randomUUID().toString().substring(0, 8), true, "normal", 5);
    a.put(
        "body", "A Nvidia anunciou uma fábrica no Brasil com investimento bilionário. ".repeat(8));
    publish(a);
    String id = (String) a.get("id");
    var writer = org.mockito.Mockito.mock(br.com.radar.content.GeminiClient.class);
    var speech = org.mockito.Mockito.mock(br.com.radar.content.GeminiSpeech.class);
    org.mockito.Mockito.when(writer.configured()).thenReturn(true);
    org.mockito.Mockito.when(speech.configured()).thenReturn(true);
    org.mockito.Mockito.when(speech.signature()).thenReturn(audioSignature);
    org.mockito.Mockito.when(speech.speak(org.mockito.ArgumentMatchers.anyString()))
        .thenThrow(new br.com.radar.content.GeminiClient.Failure("tts_http_400"));
    var jdbc = new org.springframework.jdbc.core.JdbcTemplate(dataSource);
    var quota = new br.com.radar.content.AudioQuota(jdbc);
    String person = "quota-" + UUID.randomUUID();
    quota.charge(person, "free", id, true);
    assertThat(quota.usage(person, "free").used()).isEqualTo(1);
    var audio =
        br.com.radar.content.ArticleAudioTestAccess.create(
            jdbc, writer, speech, rssFetcher, Runnable::run);
    var stored = contentRepository.find(id);
    audio.request(stored);
    assertThat(audio.status(stored).status()).isEqualTo("failed");
    assertThat(quota.usage(person, "free").used()).isZero();
    assertThat(quota.usage(person, "free").month().used()).isZero();
  }

  @Test
  void audioNewsHasADailyQuotaPerPlanCountingEachArticleOnce() throws Exception {
    var quota =
        new br.com.radar.content.AudioQuota(
            new org.springframework.jdbc.core.JdbcTemplate(dataSource));
    String person = "quota-" + UUID.randomUUID();
    for (int i = 1; i <= br.com.radar.user.Plans.AUDIO_DAILY_FREE; i++)
      quota.charge(person, "free", "materia-" + i, false);
    // A mesma matéria de novo não gasta.
    quota.charge(person, "free", "materia-1", false);
    var usage = quota.usage(person, "free");
    assertThat(usage.used()).isEqualTo(br.com.radar.user.Plans.AUDIO_DAILY_FREE);
    assertThat(usage.remaining()).isZero();
    assertThatThrownBy(() -> quota.charge(person, "free", "materia-nova", false))
        .isInstanceOfSatisfying(
            br.com.radar.common.ApiException.class,
            e -> {
              assertThat(e.code).isEqualTo("plan_limit");
              assertThat(e.status.value()).isEqualTo(429);
            });
    // Virando Pro no mesmo dia, ganha as 20 a mais.
    quota.charge(person, "pro", "materia-nova", false);
    assertThat(quota.usage(person, "pro").remaining())
        .isEqualTo(br.com.radar.user.Plans.AUDIO_DAILY_PRO - 4);

    mvc.perform(get("/v1/audio/usage").header("Authorization", "Bearer " + user))
        .andExpect(status().isOk())
        .andExpect(jsonPath("$.limit").value(br.com.radar.user.Plans.AUDIO_DAILY_FREE))
        .andExpect(
            jsonPath("$.month.limit").value(br.com.radar.user.Plans.NARRATIONS_MONTHLY_FREE));
  }

  @Test
  void newNarrationsHaveAMonthlyCapButReadyAudioDoesNot() {
    var jdbc = new org.springframework.jdbc.core.JdbcTemplate(dataSource);
    String person = "teto-" + UUID.randomUUID();
    int cap = br.com.radar.user.Plans.NARRATIONS_MONTHLY_PRO;
    // 15 por dia em dois dias: chega ao teto do mês sem passar do limite do dia.
    for (int i = 0; i < cap; i++)
      quotaAt(jdbc, i < 15 ? "2027-03-10" : "2027-03-11").charge(person, "pro", "nova-" + i, true);
    var later = quotaAt(jdbc, "2027-03-20");
    assertThat(later.usage(person, "pro").month().remaining()).isZero();
    assertThat(later.usage(person, "pro").month().resetsAt()).isEqualTo("2027-04-01T00:00:00Z");
    assertThatThrownBy(() -> later.charge(person, "pro", "mais-uma", true))
        .isInstanceOfSatisfying(
            br.com.radar.common.ApiException.class,
            e -> {
              assertThat(e.code).isEqualTo("rate_limited");
              assertThat(e.getMessage()).contains("narrações novas este mês");
            });
    // Matéria já narrada continua liberada e não mexe no teto.
    later.charge(person, "pro", "ja-pronta", false);
    assertThat(later.usage(person, "pro").used()).isEqualTo(1);
    assertThat(later.usage(person, "pro").month().used()).isEqualTo(cap);

    // A limpeza diária guarda o que conta no mês e apaga o resto; no mês seguinte zera.
    br.com.radar.content.ArticleAudioTestAccess.cleanUp(quotaAt(jdbc, "2027-03-25"));
    assertThat(quotaAt(jdbc, "2027-03-25").usage(person, "pro").month().used()).isEqualTo(cap);
    var april = quotaAt(jdbc, "2027-04-01");
    assertThat(april.usage(person, "pro").month().used()).isZero();
    april.charge(person, "pro", "mais-uma", true);
    assertThat(april.usage(person, "pro").month().used()).isEqualTo(1);
  }

  private static br.com.radar.content.AudioQuota quotaAt(
      org.springframework.jdbc.core.JdbcTemplate jdbc, String day) {
    return br.com.radar.content.ArticleAudioTestAccess.quota(
        jdbc,
        java.time.Clock.fixed(
            java.time.Instant.parse(day + "T12:00:00Z"), java.time.ZoneOffset.UTC));
  }

  @Test
  void webAppIsServedUnderAppWithoutSignIn() throws Exception {
    var dir = java.nio.file.Path.of("target/test-web");
    java.nio.file.Files.createDirectories(dir);
    java.nio.file.Files.writeString(dir.resolve("index.html"), "<title>NewsHertz</title>");
    mvc.perform(get("/app")).andExpect(status().is3xxRedirection());
    mvc.perform(get("/app/")).andExpect(status().isOk());
    mvc.perform(get("/app/index.html"))
        .andExpect(status().isOk())
        .andExpect(content().string(org.hamcrest.Matchers.containsString("NewsHertz")))
        .andExpect(header().string("Cache-Control", "no-cache"));
    mvc.perform(get("/v1/me")).andExpect(status().isUnauthorized());
    // As imagens do painel são públicas: sem token, matéria inexistente dá 404 (não 401).
    mvc.perform(get("/m/nao-existe/og.png")).andExpect(status().isNotFound());
    mvc.perform(get("/m/nao-existe/story.png")).andExpect(status().isNotFound());
    mvc.perform(
            post("/v1/auth/anonymous")
                .header("Origin", br.com.radar.content.SharedArticleController.HOST)
                .contentType(MediaType.APPLICATION_JSON)
                .content("{\"platform\":\"other\"}"))
        .andExpect(status().isOk());
  }
}
