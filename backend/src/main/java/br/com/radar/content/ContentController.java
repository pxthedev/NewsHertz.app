package br.com.radar.content;

import static br.com.radar.content.ContentModels.*;

import br.com.radar.auth.IdentityRepository;
import br.com.radar.common.ApiException;
import br.com.radar.user.UserRepository;
import jakarta.validation.constraints.*;
import java.time.Instant;
import java.util.*;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/v1")
public class ContentController {
  private final ContentRepository repo;
  private final ContentService service;
  private final UserRepository users;
  private final ArticleTranslation translations;
  private final IdentityRepository identities;
  private final BipChat bip;
  private final BipScript scripts;
  private final ArticleTextTranslation texts;

  public ContentController(
      ContentRepository repo,
      ContentService service,
      UserRepository users,
      ArticleTranslation translations,
      IdentityRepository identities,
      BipChat bip,
      BipScript scripts,
      ArticleTextTranslation texts) {
    this.repo = repo;
    this.service = service;
    this.users = users;
    this.translations = translations;
    this.identities = identities;
    this.bip = bip;
    this.scripts = scripts;
    this.texts = texts;
  }

  public record BipChatRequest(
      List<BipChat.Message> messages,
      String language,
      @Size(max = 400) String topics,
      @Size(max = 200) String articleId) {}

  /**
   * Bate-papo com o Bip sobre as matérias recentes do feed da pessoa e, se vier [articleId], sobre
   * a matéria que ela está lendo. Só para quem tem conta.
   */
  @PostMapping("/bip/chat")
  BipChat.Reply bipChat(@AuthenticationPrincipal Jwt jwt, @RequestBody BipChatRequest body) {
    requireAccount(jwt, "Entre com uma conta para conversar com o Bip.");
    var followed = topics(jwt, body.topics());
    var recent =
        repo.feed(jwt.getSubject(), "for-you", false, null, null, null, 15, followed).items();
    return bip.answer(
        jwt.getSubject(),
        users.plan(jwt.getSubject()),
        body.messages(),
        body.language() == null ? "pt" : body.language(),
        recent,
        reading(body.articleId()));
  }

  /** Quanto a pessoa já usou do Bip hoje e o limite do plano dela. */
  @GetMapping("/bip/usage")
  BipChat.Usage bipUsage(@AuthenticationPrincipal Jwt jwt) {
    requireAccount(jwt, "Entre com uma conta para conversar com o Bip.");
    return bip.usage(jwt.getSubject(), users.plan(jwt.getSubject()));
  }

  public record BipScriptRequest(
      @NotNull @Size(min = 1, max = BipScript.MAX_ARTICLES)
          List<@NotNull @Pattern(regexp = "[a-z0-9-]{1,100}") String> articleIds,
      @Pattern(regexp = "short|long") String format,
      @Pattern(regexp = "informativo|descontraido|analitico") String tone,
      String language) {}

  /**
   * Roteiro de vídeo sobre as matérias escolhidas, escrito pelo Bip. Só no plano Pro; conta como
   * uma mensagem na cota diária do Bip.
   */
  @PostMapping("/bip/script")
  BipScript.Script bipScript(
      @AuthenticationPrincipal Jwt jwt,
      @jakarta.validation.Valid @RequestBody BipScriptRequest body) {
    requireAccount(jwt, "Entre com uma conta para usar o Bip.");
    String plan = users.plan(jwt.getSubject());
    BipScript.requirePro(plan);
    var found = repo.byIds(List.copyOf(new LinkedHashSet<>(body.articleIds())));
    if (found.isEmpty()) throw ApiException.missing();
    return scripts.write(
        jwt.getSubject(), plan, found, body.format(), body.tone(), body.language());
  }

  /** A matéria aberta na tela; some do contexto se o id não existir mais. */
  private Article reading(String id) {
    if (id == null || id.isBlank()) return null;
    try {
      return repo.find(id.strip());
    } catch (ApiException e) {
      return null;
    }
  }

  private void requireAccount(Jwt jwt, String message) {
    if (identities.user(jwt.getSubject()).getString("email") == null)
      throw new ApiException(
          org.springframework.http.HttpStatus.FORBIDDEN, "account_required", message);
  }

  @GetMapping("/home")
  Map<String, Object> home(
      @AuthenticationPrincipal Jwt jwt,
      @RequestParam(defaultValue = "false") boolean rumors,
      @RequestParam(required = false) String topics) {
    return service.home(rumors, topics(jwt, topics));
  }

  @GetMapping("/feed")
  Page<Article> feed(
      @AuthenticationPrincipal Jwt jwt,
      @RequestParam(defaultValue = "for-you") String filter,
      @RequestParam(defaultValue = "false") boolean rumors,
      @RequestParam(required = false) String cursor,
      @RequestParam(defaultValue = "20") @Min(1) @Max(100) int limit,
      @RequestParam(required = false) String topics) {
    return repo.feed(
        jwt.getSubject(), filter, rumors, null, null, cursor, limit, topics(jwt, topics));
  }

  @GetMapping("/feed/new-count")
  Map<String, Integer> count(
      @AuthenticationPrincipal Jwt jwt,
      @RequestParam Instant since,
      @RequestParam(defaultValue = "for-you") String filter,
      @RequestParam(defaultValue = "false") boolean rumors,
      @RequestParam(required = false) String topics) {
    return Map.of(
        "count", repo.newCount(jwt.getSubject(), filter, rumors, since, topics(jwt, topics)));
  }

  /**
   * Tópicos seguidos: os enviados pelo app (que guarda a escolha também para quem não tem conta)
   * ou, sem o parâmetro, os das preferências salvas. Lista vazia = todos os tópicos.
   */
  private List<String> topics(Jwt jwt, String requested) {
    if (requested != null)
      return Arrays.stream(requested.split(","))
          .map(String::strip)
          .filter(topic -> topic.matches(ContentModels.CATEGORY))
          .distinct()
          .toList();
    return jwt == null ? List.of() : users.topics(jwt.getSubject());
  }

  @GetMapping("/articles/{id}")
  Article article(@PathVariable String id) {
    return repo.find(id);
  }

  /**
   * Matéria no idioma do app. Vale também sem conta: cada matéria é traduzida uma vez por idioma e
   * a tradução serve para todos.
   */
  @GetMapping("/articles/{id}/translation")
  ArticleTranslation.Translated translation(
      @PathVariable String id, @RequestParam String language) {
    return translations.translate(repo.find(id), language);
  }

  public record TextTranslationRequest(
      @NotNull @Size(min = 1, max = ArticleTextTranslation.MAX_PARAGRAPHS)
          List<@NotBlank @Size(max = 20_000) String> paragraphs,
      @NotNull @Pattern(regexp = "pt|en|es") String language) {}

  /**
   * Traduz o texto completo que o app leu no site do veículo. Só para matéria estrangeira; o texto
   * não é gravado.
   */
  @PostMapping("/articles/{id}/text-translation")
  Map<String, List<String>> textTranslation(
      @AuthenticationPrincipal Jwt jwt,
      @PathVariable String id,
      @jakarta.validation.Valid @RequestBody TextTranslationRequest body) {
    var article = repo.find(id);
    if (article.sources().stream().noneMatch(s -> ForeignPublishers.contains(s.url())))
      throw ApiException.invalid("Esta matéria já está em português.");
    return Map.of(
        "paragraphs", texts.translate(jwt.getSubject(), body.paragraphs(), body.language()));
  }

  @GetMapping("/articles/headline-translations")
  Map<String, String> headlineTranslations(
      @RequestParam @Size(max = 1600) String ids, @RequestParam String language) {
    var articleIds = new LinkedHashSet<>(Arrays.asList(ids.split(",")));
    if (articleIds.size() > 15
        || articleIds.stream().anyMatch(id -> !id.matches("[a-z0-9-]{1,100}"))) {
      throw ApiException.invalid("Informe até 15 identificadores válidos.");
    }
    return translations.headlines(repo.byIds(List.copyOf(articleIds)), language);
  }

  @GetMapping("/articles")
  Map<String, Object> articles(@RequestParam @Size(max = 10100) String ids) {
    return Map.of("items", repo.byIds(ids.isBlank() ? List.of() : Arrays.asList(ids.split(","))));
  }

  @GetMapping("/topics/{slug}")
  Map<String, Object> topic(
      @AuthenticationPrincipal Jwt jwt,
      @PathVariable String slug,
      @RequestParam(required = false) @Size(max = 100) String company,
      @RequestParam(required = false) String cursor,
      @RequestParam(defaultValue = "false") boolean rumors) {
    return service.topic(jwt.getSubject(), slug, company, cursor, rumors);
  }

  @GetMapping("/explore")
  Map<String, Object> explore() {
    var result = new LinkedHashMap<>(service.explore());
    result.put("trending", users.trending());
    return result;
  }

  @GetMapping("/search")
  Map<String, Object> search(
      @RequestParam @Size(max = 200) String q,
      @RequestParam(defaultValue = "false") boolean rumors) {
    return service.search(q, rumors);
  }

  @GetMapping("/live/{id}")
  LiveEvent live(@PathVariable String id) {
    return repo.live(id);
  }
}
